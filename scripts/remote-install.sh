#!/usr/bin/env bash
set -euo pipefail

REPO="rayanrayanhussain9-coder/CmdX"
LABEL="com.rayan.CmdX"
RELEASE_ZIP_URL="https://github.com/${REPO}/releases/latest/download/CmdX-macOS-universal.zip"
RELEASE_SHA_URL="https://github.com/${REPO}/releases/latest/download/CmdX-macOS-universal.zip.sha256"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: CmdX only runs on macOS." >&2
  exit 1
fi

MACOS_VER="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VER%%.*}"
if [[ "${MACOS_MAJOR}" -lt 13 ]]; then
  echo "Error: CmdX requires macOS 13.0 or later (detected ${MACOS_VER})." >&2
  exit 1
fi

if [[ -n "${CMDX_INSTALL_DIR:-}" ]]; then
  INSTALL_DIR="${CMDX_INSTALL_DIR}"
elif [[ -w "/Applications" ]]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="${HOME}/Applications"
fi
mkdir -p "${INSTALL_DIR}"

TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

FROM_SOURCE=0
for arg in "$@"; do
  if [[ "${arg}" == "--from-source" ]]; then
    FROM_SOURCE=1
  fi
done

install_launchagent() {
  local app_exec="$1"
  local launch_agents_dir="${HOME}/Library/LaunchAgents"
  local plist_path="${launch_agents_dir}/${LABEL}.plist"
  local log_dir="${HOME}/Library/Logs"
  local uid_num
  uid_num="$(id -u)"

  mkdir -p "${launch_agents_dir}" "${log_dir}"

  cat > "${plist_path}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${app_exec}</string>
    </array>
    <key>AssociatedBundleIdentifiers</key>
    <array>
        <string>${LABEL}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ThrottleInterval</key>
    <integer>2</integer>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardOutPath</key>
    <string>${log_dir}/CmdX.log</string>
    <key>StandardErrorPath</key>
    <string>${log_dir}/CmdX.log</string>
</dict>
</plist>
EOF

  chmod 644 "${plist_path}"

  launchctl bootout "gui/${uid_num}/${LABEL}" 2>/dev/null || true
  pkill -x CmdX 2>/dev/null || true
  sleep 0.3

  launchctl bootstrap "gui/${uid_num}" "${plist_path}"
  launchctl enable "gui/${uid_num}/${LABEL}" 2>/dev/null || true
  launchctl kickstart -k "gui/${uid_num}/${LABEL}"
}

if [[ "${FROM_SOURCE}" -eq 0 ]]; then
  echo "==> Downloading CmdX (Universal macOS app) from GitHub Releases..."
  if curl -fsSL "${RELEASE_ZIP_URL}" -o "${TMP_DIR}/CmdX.zip"; then
    if curl -fsSL "${RELEASE_SHA_URL}" -o "${TMP_DIR}/CmdX.zip.sha256" 2>/dev/null; then
      EXPECTED_SHA="$(awk '{print $1}' "${TMP_DIR}/CmdX.zip.sha256")"
      ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/CmdX.zip" | awk '{print $1}')"
      if [[ "${EXPECTED_SHA}" != "${ACTUAL_SHA}" ]]; then
        echo "Error: SHA-256 verification failed!" >&2
        exit 1
      fi
      echo "==> SHA-256 verified."
    fi

    ditto -x -k "${TMP_DIR}/CmdX.zip" "${TMP_DIR}/extract"
    if [[ ! -d "${TMP_DIR}/extract/CmdX.app" ]]; then
      echo "Error: CmdX.app missing inside downloaded archive." >&2
      exit 1
    fi

    launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
    pkill -x CmdX 2>/dev/null || true
    sleep 0.2

    rm -rf "${INSTALL_DIR}/CmdX.app"
    ditto "${TMP_DIR}/extract/CmdX.app" "${INSTALL_DIR}/CmdX.app"
    xattr -dr com.apple.quarantine "${INSTALL_DIR}/CmdX.app" 2>/dev/null || true

    if ! codesign --verify --deep --strict "${INSTALL_DIR}/CmdX.app" 2>/dev/null; then
      codesign --force --deep --sign - "${INSTALL_DIR}/CmdX.app"
    fi

    install_launchagent "${INSTALL_DIR}/CmdX.app/Contents/MacOS/CmdX"
    echo ""
    echo "CmdX installed to ${INSTALL_DIR}/CmdX.app and started!"
    echo "Next step (one-time): enable CmdX in:"
    echo "  System Settings -> Privacy & Security -> Accessibility"
    echo "  (or 'Device Control and Data Access' on macOS 27+)"
    exit 0
  else
    echo "==> Prebuilt release not available; falling back to building from source..."
  fi
fi

if ! command -v git >/dev/null 2>&1 || ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: Building from source requires git and Xcode Command Line Tools (xcode-select --install)." >&2
  exit 1
fi

echo "==> Cloning ${REPO} and building from source..."
git clone --depth 1 "https://github.com/${REPO}.git" "${TMP_DIR}/CmdX"
cd "${TMP_DIR}/CmdX"
chmod +x build.sh install.sh uninstall.sh
CMDX_INSTALL_DIR="${INSTALL_DIR}" ./install.sh

echo ""
echo "CmdX built, installed to ${INSTALL_DIR}/CmdX.app, and started!"
echo "Next step (one-time): enable CmdX in:"
echo "  System Settings -> Privacy & Security -> Accessibility"
echo "  (or 'Device Control and Data Access' on macOS 27+)"
