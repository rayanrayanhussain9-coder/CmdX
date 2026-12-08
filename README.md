# CmdX — True `⌘X` Cut & Move for macOS Finder

[![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)](https://github.com/rayanrayanhussain9-coder/CmdX)
[![Universal Binary](https://img.shields.io/badge/Architecture-Apple%20Silicon%20%2B%20Intel-blue)](https://github.com/rayanrayanhussain9-coder/CmdX/releases)
[![Swift](https://img.shields.io/badge/Built%20With-Native%20Swift-orange?logo=swift)](https://github.com/rayanrayanhussain9-coder/CmdX)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**CmdX** brings native **`⌘X` (Cut) → `⌘V` (Move)** for files and folders to macOS **Finder** and **Desktop**, without breaking normal `⌘X` text cutting anywhere else on your Mac.

On macOS, `⌘X` works inside text editors, yet pressing `⌘X` on files in Finder only produces an error beep—forcing you to remember `⌘C` followed by `⌘⌥V` (*Move Items Here*). **CmdX** bridges that gap transparently at the event level while staying light, native, and always-on.

---

## Install via Terminal (Recommended)

Run this single command in **Terminal** on any Mac (macOS 13+, Apple Silicon or Intel — **no Xcode required**):

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/rayanrayanhussain9-coder/CmdX/main/scripts/remote-install.sh)"
```

What this command does automatically:
1. Downloads the latest Universal (`arm64` + `x86_64`) `CmdX.app` release from GitHub Releases and verifies its SHA-256 checksum.
2. Installs `CmdX.app` into `/Applications` (or `~/Applications` if `/Applications` is not writable).
3. Installs and starts the `LaunchAgent` (`~/Library/LaunchAgents/com.rayan.CmdX.plist`) so `CmdX` starts on every login and relaunches automatically if ever stopped.

### Alternative: Build & Install from Source

```bash
git clone https://github.com/rayanrayanhussain9-coder/CmdX.git
cd CmdX
chmod +x build.sh install.sh uninstall.sh
./install.sh
```

---

## One-Time Permission Setup

macOS requires explicit user approval for global keyboard shortcut handling (`CGEventTap`) and Finder context detection (`AXUIElement`):

1. After installation, click **`⚠️ CmdX`** in the top-right menu bar → **Grant Accessibility Permission…**  
   *(Or open **System Settings → Privacy & Security → Accessibility**, labeled **Device Control and Data Access** on macOS 27+.)*
2. Toggle **CmdX** **ON** (or click **`+`** and add `/Applications/CmdX.app`).
3. Within ~1 second, the menu bar icon switches to **scissors (`✂️`)**—no restart required.

> **Tip:** If you later rebuild `CmdX.app` from source, its ad-hoc signature (`CDHash`) changes. Remove the old entry (`-`) and re-add `CmdX.app` (`+`) in Accessibility / Device Control settings so macOS trusts the new build.

---

## Key Features

- **Natural `⌘X` → `⌘V` File Workflow**: Select any file(s) or folder(s) in Finder (Icon, List, Column, Gallery views, or Desktop), press `⌘X`, navigate anywhere else, and press `⌘V` to move them using macOS's native *Move Items Here* (`⌘⌥V`) operation.
- **Smart Text-Editing Protection**: Uses Accessibility focus inspection (`FinderAXHelper`) to detect text inputs (`AXTextField`, `AXTextArea`, `AXSearchField`, `AXComboBox`, `AXStaticText`, `AXWebArea`, or settable/selected text). Renaming a file, typing in Finder Search (`⌘F`), Go to Folder (`⌘⇧G`), Get Info (`⌘I`), Spotlight/overlay panels, or any other app passes `⌘X` and `⌘V` through untouched.
- **Clipboard Change Guard**: Tracks `NSPasteboard.general.changeCount`. If you cut a file and then copy text or another file with `⌘C` before pasting, pending move mode automatically clears so `⌘V` never moves the wrong item.
- **One-Shot Move Safety**: Move mode automatically clears after `⌘V` runs once, preventing accidental duplicate moves if you press `⌘V` again.
- **Menu Bar Controls & Optional HUD**:
  - `LSUIElement = true` accessory app (no Dock icon or startup window clutter).
  - Live menu bar status icon (`✂️` idle, highlighted badge with item count when cut is armed, `⚠️` when permissions are needed, `⏸` when paused).
  - Click-through, non-activating translucent floating HUD pill (`Cut "Notes" — ⌘V to move` / `Moved "Notes"`).
  - Optional subtle system sound feedback (`Tink` / `Pop`), plus **Cancel Pending Cut**, **Pause Cmd+X**, and **Restart CmdX** controls.
- **Always-On Persistence (`LaunchAgent`)**: Configured with `RunAtLoad = true`, `KeepAlive = true`, `ThrottleInterval = 2`, `LimitLoadToSessionType = Aqua`, `ProcessType = Interactive`, and App Nap prevention (`ProcessInfo.beginActivity`).

---

## Why CmdX Adapts Easily to Any Mac

| Adaptation Area | How CmdX Handles It |
| --- | --- |
| **Apple Silicon & Intel** | `build.sh` compiles both `arm64` and `x86_64` slices into a single Universal Mach-O binary (`lipo`). |
| **macOS 13 through 27+** | Uses standard AppKit, CoreGraphics, Carbon, and ApplicationServices APIs; handles both **Accessibility** and macOS 27's **Device Control and Data Access** seamlessly. |
| **Keyboard Layouts & Languages** | Uses `TISCopyCurrentASCIICapableKeyboardLayoutInputSource` + `UCKeyTranslate` to dynamically resolve `X`, `C`, and `V` on QWERTY, Dvorak, Colemak, AZERTY, QWERTZ, and non-Latin input sources (automatically refreshing on layout switch). |
| **Install Permissions** | Installs into `/Applications` when writable, or automatically falls back to `~/Applications` with zero `sudo` prompts. |
| **Zero External Dependencies** | Written in pure Swift (~550 lines total) with no CocoaPods, SPM packages, Python, or Node runtime required. |
| **Sleep, Wake & Finder Restarts** | Re-checks and re-enables `CGEventTap` on system wake (`didWakeNotification`), tap timeouts, and Finder restarts. |

---

## How It Works Under the Hood

1. **Event Tap (`CutCoordinator`)**: Listens on `.cgSessionEventTap` (`.headInsertEventTap`) for `.keyDown` / `.keyUp` events matching strictly `⌘` (`[.maskCommand]`, ignoring `⇧`/`⌃`/`⌥` combos like `⌘⌥V` or `⌘⇧X`).
2. **Context Verification (`FinderAXHelper`)**: When `⌘X` or `⌘V` arrives while Finder is frontmost (`com.apple.finder`), `FinderAXHelper` checks `AXUIElementCreateSystemWide()` (catching Spotlight/Raycast overlays) and Finder's `AXFocusedUIElement` to ensure focus is on a file container rather than a text field.
3. **Clean Synthetic Event Dispatch**: Hardware `CGEvent`s carry a pre-populated Unicode character buffer, so mutating only the keycode/flags in-place can cause `NSMenu.performKeyEquivalent` to reject the remapped shortcut. Instead, `CmdX` suppresses the raw event and dispatches fresh tagged `CGEvent` key pairs (`eventSourceUserData = 0x434D4458`) via `buildSyntheticKeyEvents`:
   - `⌘X` → synthetic `⌘C`, followed by asynchronous pasteboard verification (`changeCount` + `public.file-url`).
   - `⌘V` (while move mode is armed and `changeCount` matches) → clears cut state and dispatches synthetic `⌘⌥V` (*Move Items Here*).

---

## Project Layout

```text
CmdX/
├── Info.plist                      # App bundle metadata (LSUIElement = true, com.rayan.CmdX)
├── build.sh                        # Compiles Universal binary, generates icon, signs & stages/installs
├── install.sh                      # Builds, installs CmdX.app, writes & starts LaunchAgent
├── uninstall.sh                    # Stops LaunchAgent and optionally removes CmdX.app
├── Sources/
│   ├── main.swift                  # Single-instance guard & NSApplication accessory entrypoint
│   ├── AppDelegate.swift           # Menu bar UI, permission polling, LaunchAgent/App Nap setup
│   ├── CutCoordinator.swift        # CGEventTap engine, layout resolver, pasteboard watcher
│   ├── FinderAXHelper.swift        # Accessibility text-editing & selection context guards
│   └── CutHUDWindow.swift          # Non-activating translucent floating HUD pill
├── Tests/
│   └── run_tests.swift             # Unit checks for AX context, coordinator state & NSMenu shortcuts
├── scripts/
│   ├── make_icon.swift             # Vector AppIcon.icns generator via CoreGraphics + iconutil
│   └── remote-install.sh           # One-line terminal installer (GitHub Releases + source fallback)
└── .github/workflows/
    └── release.yml                 # Automated Universal macOS release workflow on v* tags
```

---

## Troubleshooting & Logs

Check the runtime log at any time:

```bash
cat ~/Library/Logs/CmdX.log
```

Check LaunchAgent status:

```bash
launchctl print "gui/$(id -u)/com.rayan.CmdX"
```

Run unit tests locally:

```bash
mkdir -p .build
swiftc -swift-version 5 -parse-as-library \
  -framework Cocoa -framework Carbon -framework ApplicationServices \
  Sources/FinderAXHelper.swift Sources/CutCoordinator.swift Tests/run_tests.swift \
  -o .build/test_runner && ./.build/test_runner
```

---

## Uninstall

If installed locally from a cloned repo:

```bash
./uninstall.sh --remove-app
```

Or directly via Terminal without cloning:

```bash
curl -fsSL https://raw.githubusercontent.com/rayanrayanhussain9-coder/CmdX/main/uninstall.sh | bash -s -- --remove-app
```
