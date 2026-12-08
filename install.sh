#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="com.rayan.CmdX"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
PLIST_PATH="${LAUNCH_AGENTS_DIR}/${LABEL}.plist"
LOG_DIR="${HOME}/Library/Logs"
UID_NUM="$(id -u)"

if [[ -n "${CMDX_INSTALL_DIR:-}" ]]; then
  INSTALL_DIR="${CMDX_INSTALL_DIR}"
elif [[ -w "/Applications" ]]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="${HOME}/Applications"
  mkdir -p "${INSTALL_DIR}"
fi

APP_BUNDLE="${INSTALL_DIR}/CmdX.app"
APP_EXEC="${APP_BUNDLE}/Contents/MacOS/CmdX"

CMDX_INSTALL_DIR="${INSTALL_DIR}" "${ROOT_DIR}/build.sh"

mkdir -p "${LAUNCH_AGENTS_DIR}" "${LOG_DIR}"

echo "==> Writing LaunchAgent ${PLIST_PATH}..."
cat > "${PLIST_PATH}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${APP_EXEC}</string>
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
    <string>${LOG_DIR}/CmdX.log</string>
    <key>StandardErrorPath</key>
    <string>${LOG_DIR}/CmdX.log</string>
</dict>
</plist>
EOF

chmod 644 "${PLIST_PATH}"

echo "==> Loading and starting LaunchAgent (${LABEL})..."
launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
pkill -x CmdX 2>/dev/null || true
sleep 0.3

launchctl bootstrap "gui/${UID_NUM}" "${PLIST_PATH}"
launchctl enable "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
launchctl kickstart -k "gui/${UID_NUM}/${LABEL}"

echo "==> Installed to ${APP_BUNDLE} and running!"
launchctl print "gui/${UID_NUM}/${LABEL}" | grep -E "state =|pid =|last exit code" || true
