#!/usr/bin/env bash
set -euo pipefail

LABEL="com.rayan.CmdX"
PLIST_PATH="${HOME}/Library/LaunchAgents/${LABEL}.plist"
UID_NUM="$(id -u)"

echo "==> Stopping and removing LaunchAgent (${LABEL})..."
launchctl bootout "gui/${UID_NUM}/${LABEL}" 2>/dev/null || true
rm -f "${PLIST_PATH}"
pkill -x CmdX 2>/dev/null || true

if [[ "${1:-}" == "--remove-app" ]]; then
  for dir in "/Applications" "${HOME}/Applications"; do
    if [[ -d "${dir}/CmdX.app" ]]; then
      echo "==> Removing ${dir}/CmdX.app..."
      rm -rf "${dir}/CmdX.app"
    fi
  done
fi

echo "==> Uninstalled CmdX auto-launch."
