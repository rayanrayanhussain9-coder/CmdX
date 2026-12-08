#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="CmdX"
BUILD_DIR="${ROOT_DIR}/.build"
STAGE_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
ICONSET_DIR="${BUILD_DIR}/AppIcon.iconset"
ZIP_PATH="${BUILD_DIR}/${APP_NAME}-macOS-universal.zip"

STAGE_ONLY=0
PACKAGE_ZIP=0
for arg in "$@"; do
  case "${arg}" in
    --stage-only) STAGE_ONLY=1 ;;
    --package-zip) PACKAGE_ZIP=1 ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

if [[ -n "${CMDX_INSTALL_DIR:-}" ]]; then
  INSTALL_DIR="${CMDX_INSTALL_DIR}"
elif [[ -w "/Applications" ]]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="${HOME}/Applications"
fi
APP_BUNDLE="${INSTALL_DIR}/${APP_NAME}.app"

SWIFT_SOURCES=(
  "${ROOT_DIR}/Sources/main.swift"
  "${ROOT_DIR}/Sources/AppDelegate.swift"
  "${ROOT_DIR}/Sources/CutCoordinator.swift"
  "${ROOT_DIR}/Sources/FinderAXHelper.swift"
  "${ROOT_DIR}/Sources/CutHUDWindow.swift"
)

COMMON_FLAGS=(
  -O
  -swift-version 5
  -framework Cocoa
  -framework Carbon
  -framework ApplicationServices
)

echo "==> Building ${APP_NAME}.app..."
rm -rf "${BUILD_DIR}"
mkdir -p "${STAGE_BUNDLE}/Contents/MacOS" "${STAGE_BUNDLE}/Contents/Resources"

echo "==> Compiling Universal / host slices..."
BUILT_ARM64=0
BUILT_X86=0

if swiftc "${COMMON_FLAGS[@]}" -target arm64-apple-macosx13.0 "${SWIFT_SOURCES[@]}" -o "${BUILD_DIR}/${APP_NAME}-arm64" 2>/dev/null; then
  BUILT_ARM64=1
fi
if swiftc "${COMMON_FLAGS[@]}" -target x86_64-apple-macosx13.0 "${SWIFT_SOURCES[@]}" -o "${BUILD_DIR}/${APP_NAME}-x86_64" 2>/dev/null; then
  BUILT_X86=1
fi

if [[ "${BUILT_ARM64}" -eq 1 && "${BUILT_X86}" -eq 1 ]]; then
  echo "==> Creating Universal binary (arm64 + x86_64)..."
  lipo -create \
    "${BUILD_DIR}/${APP_NAME}-arm64" \
    "${BUILD_DIR}/${APP_NAME}-x86_64" \
    -output "${STAGE_BUNDLE}/Contents/MacOS/${APP_NAME}"
elif [[ "${BUILT_ARM64}" -eq 1 ]]; then
  echo "==> Creating arm64 binary..."
  cp "${BUILD_DIR}/${APP_NAME}-arm64" "${STAGE_BUNDLE}/Contents/MacOS/${APP_NAME}"
elif [[ "${BUILT_X86}" -eq 1 ]]; then
  echo "==> Creating x86_64 binary..."
  cp "${BUILD_DIR}/${APP_NAME}-x86_64" "${STAGE_BUNDLE}/Contents/MacOS/${APP_NAME}"
else
  echo "==> Falling back to host toolchain build..."
  swiftc "${COMMON_FLAGS[@]}" "${SWIFT_SOURCES[@]}" -o "${STAGE_BUNDLE}/Contents/MacOS/${APP_NAME}"
fi

cp "${ROOT_DIR}/Info.plist" "${STAGE_BUNDLE}/Contents/Info.plist"

echo "==> Generating AppIcon.icns..."
swift "${ROOT_DIR}/scripts/make_icon.swift" "${ICONSET_DIR}"
iconutil -c icns "${ICONSET_DIR}" -o "${STAGE_BUNDLE}/Contents/Resources/AppIcon.icns"

echo "==> Ad-hoc code signing staged bundle..."
codesign --force --deep --sign - "${STAGE_BUNDLE}"
codesign --verify --deep --strict "${STAGE_BUNDLE}"

if [[ "${PACKAGE_ZIP}" -eq 1 ]]; then
  echo "==> Packaging ${ZIP_PATH}..."
  ditto -c -k --keepParent "${STAGE_BUNDLE}" "${ZIP_PATH}"
  (cd "${BUILD_DIR}" && shasum -a 256 "$(basename "${ZIP_PATH}")" > "$(basename "${ZIP_PATH}").sha256")
fi

if [[ "${STAGE_ONLY}" -eq 0 ]]; then
  echo "==> Installing to ${APP_BUNDLE}..."
  mkdir -p "${INSTALL_DIR}"
  rm -rf "${APP_BUNDLE}"
  ditto "${STAGE_BUNDLE}" "${APP_BUNDLE}"
  codesign --force --deep --sign - "${APP_BUNDLE}"
  echo "==> Done: ${APP_BUNDLE}"
else
  echo "==> Staged only (--stage-only): ${STAGE_BUNDLE}"
fi
