import Cocoa
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate, CutCoordinatorDelegate {
    private enum DefaultsKey {
        static let showHUD = "CmdX.showHUD"
        static let playSound = "CmdX.playSound"
    }

    private var statusItem: NSStatusItem!
    private let coordinator = CutCoordinator()
    private let hudWindow = CutHUDWindow()

    private var activityToken: NSObjectProtocol?
    private var trustPollTimer: Timer?
    private var watchdogTimer: Timer?
    private var lastTrustedState: Bool = false

    private let statusMenuItem = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let cutSummaryMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let clearCutMenuItem = NSMenuItem(title: "Cancel Pending Cut", action: #selector(clearPendingCut), keyEquivalent: "")
    private let pauseMenuItem = NSMenuItem(title: "Pause Cmd+X", action: #selector(togglePause), keyEquivalent: "")
    private let permissionMenuItem = NSMenuItem(title: "Grant Accessibility Permission…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
    private let hudToggleMenuItem = NSMenuItem(title: "Show Floating HUD", action: #selector(toggleHUD), keyEquivalent: "")
    private let soundToggleMenuItem = NSMenuItem(title: "Subtle Sound Feedback", action: #selector(toggleSound), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            DefaultsKey.showHUD: true,
            DefaultsKey.playSound: false
        ])

        let pid = ProcessInfo.processInfo.processIdentifier
        let trusted = AXIsProcessTrusted()
        lastTrustedState = trusted
        CutCoordinator.log("CmdX launched (PID=\(pid), AXIsProcessTrusted=\(trusted))")

        // Prevent App Nap so the CGEventTap and timers remain responsive at all times.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Keep Finder Cmd+X event interception responsive"
        )

        setupMenuBar()
        setupCoordinator()
        registerDistributedNotifications()
        activateOrPromptForAccessibility()

        // Periodic lightweight watchdog to keep event tap healthy across OS sleep/restart edge cases.
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let nowTrusted = AXIsProcessTrusted()
            if nowTrusted != self.lastTrustedState {
                self.handleTrustStateChanged(trusted: nowTrusted)
            } else {
                self.coordinator.ensureTapEnabled()
                self.updateUI()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        trustPollTimer?.invalidate()
        watchdogTimer?.invalidate()
        coordinator.stop()
        if let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
        }
        DistributedNotificationCenter.default().removeObserver(self)
    }

    // MARK: - Setup

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let menu = NSMenu()
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        cutSummaryMenuItem.isEnabled = false
        cutSummaryMenuItem.isHidden = true
        menu.addItem(cutSummaryMenuItem)

        permissionMenuItem.target = self
        permissionMenuItem.isHidden = true
        menu.addItem(permissionMenuItem)

        menu.addItem(.separator())

        clearCutMenuItem.target = self
        clearCutMenuItem.isEnabled = false
        menu.addItem(clearCutMenuItem)

        pauseMenuItem.target = self
        menu.addItem(pauseMenuItem)

        menu.addItem(.separator())

        hudToggleMenuItem.target = self
        menu.addItem(hudToggleMenuItem)

        soundToggleMenuItem.target = self
        menu.addItem(soundToggleMenuItem)

        menu.addItem(.separator())

        let autoLaunchInfo = NSMenuItem(title: "Auto-Launch: Always On (LaunchAgent)", action: nil, keyEquivalent: "")
        autoLaunchInfo.isEnabled = false
        menu.addItem(autoLaunchInfo)

        let restartItem = NSMenuItem(title: "Restart CmdX", action: #selector(restartService), keyEquivalent: "")
        restartItem.target = self
        menu.addItem(restartItem)

        statusItem.menu = menu
        updateUI()
    }

    private func setupCoordinator() {
        coordinator.delegate = self

        coordinator.onHUDMessage = { [weak self] message, symbol in
            guard UserDefaults.standard.bool(forKey: DefaultsKey.showHUD) else { return }
            self?.hudWindow.show(message: message, symbolName: symbol)
        }

        coordinator.onPlaySound = { isCut in
            guard UserDefaults.standard.bool(forKey: DefaultsKey.playSound) else { return }
            let soundName = isCut ? NSSound.Name("Tink") : NSSound.Name("Pop")
            NSSound(named: soundName)?.play()
        }
    }

    private func registerDistributedNotifications() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleActivateExistingInstance),
            name: Notification.Name("com.rayan.CmdX.activateExistingInstance"),
            object: nil
        )

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleAccessibilityChangedNotification),
            name: Notification.Name("com.apple.accessibility.api"),
            object: nil
        )
    }

    // MARK: - Accessibility & Activation

    private func activateOrPromptForAccessibility() {
        if AXIsProcessTrusted() {
            lastTrustedState = true
            _ = coordinator.start()
            updateUI()
            return
        }

        // Prompt once per untrusted launch so macOS registers CmdX in System Settings -> Accessibility.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        updateUI()
        startTrustPolling()
    }

    private func startTrustPolling() {
        trustPollTimer?.invalidate()
        trustPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if AXIsProcessTrusted() {
                self.handleTrustStateChanged(trusted: true)
            }
        }
    }

    private func handleTrustStateChanged(trusted: Bool) {
        lastTrustedState = trusted
        CutCoordinator.log("Accessibility trust changed -> \(trusted)")

        if trusted {
            trustPollTimer?.invalidate()
            trustPollTimer = nil
            if coordinator.start() {
                if UserDefaults.standard.bool(forKey: DefaultsKey.showHUD) {
                    hudWindow.show(message: "CmdX Ready — ⌘X in Finder", symbolName: "scissors")
                }
            } else {
                // If CGEventTap still fails immediately after TCC grant, restart cleanly via launchd KeepAlive.
                CutCoordinator.log("CGEventTap failed after trust change; restarting via launchd KeepAlive")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    NSApp.terminate(nil)
                }
            }
        } else {
            coordinator.stop()
            startTrustPolling()
        }
        updateUI()
    }

    // MARK: - CutCoordinatorDelegate

    func cutCoordinatorDidUpdateState(_ coordinator: CutCoordinator) {
        DispatchQueue.main.async { [weak self] in
            self?.updateUI()
        }
    }

    // MARK: - UI Updates

    private func updateUI() {
        let trusted = AXIsProcessTrusted()
        let showHUD = UserDefaults.standard.bool(forKey: DefaultsKey.showHUD)
        let playSound = UserDefaults.standard.bool(forKey: DefaultsKey.playSound)

        hudToggleMenuItem.state = showHUD ? .on : .off
        soundToggleMenuItem.state = playSound ? .on : .off

        if !trusted {
            setStatusIcon(symbolName: "exclamationmark.triangle", titleBadge: "CmdX", tooltip: "CmdX — Needs Accessibility Permission")
            statusMenuItem.title = "Needs Accessibility Permission"
            permissionMenuItem.isHidden = false
            cutSummaryMenuItem.isHidden = true
            clearCutMenuItem.isEnabled = false
            pauseMenuItem.isEnabled = false
            if trustPollTimer == nil {
                startTrustPolling()
            }
            return
        }

        permissionMenuItem.isHidden = true
        pauseMenuItem.isEnabled = true

        if coordinator.isPaused {
            setStatusIcon(symbolName: "pause.circle", titleBadge: nil, tooltip: "CmdX — Paused")
            statusMenuItem.title = "CmdX — Paused"
            pauseMenuItem.title = "Resume Cmd+X"
            cutSummaryMenuItem.isHidden = true
            clearCutMenuItem.isEnabled = false
            return
        }

        pauseMenuItem.title = "Pause Cmd+X"

        if coordinator.isCutPending {
            let count = coordinator.cutItemNames.count
            let badge = count > 1 ? "\(count)" : "•"
            setStatusIcon(
                symbolName: "scissors.circle.fill",
                titleBadge: badge,
                tooltip: "CmdX — \(count) item(s) cut, press ⌘V in Finder to move"
            )
            statusMenuItem.title = "Ready to Move (⌘V in Finder)"
            if count == 1, let first = coordinator.cutItemNames.first {
                cutSummaryMenuItem.title = "   Cut: \(first)"
            } else {
                cutSummaryMenuItem.title = "   Cut: \(count) items"
            }
            cutSummaryMenuItem.isHidden = false
            clearCutMenuItem.isEnabled = true
        } else if coordinator.isTapActive {
            setStatusIcon(symbolName: "scissors", titleBadge: nil, tooltip: "CmdX — Active in Finder (⌘X to cut, ⌘V to move)")
            statusMenuItem.title = "CmdX — Active in Finder"
            cutSummaryMenuItem.isHidden = true
            clearCutMenuItem.isEnabled = false
        } else {
            setStatusIcon(symbolName: "exclamationmark.circle", titleBadge: nil, tooltip: "CmdX — Event tap inactive, retrying…")
            statusMenuItem.title = "CmdX — Starting Event Tap…"
            cutSummaryMenuItem.isHidden = true
            clearCutMenuItem.isEnabled = false
        }
    }

    private func setStatusIcon(symbolName: String, titleBadge: String?, tooltip: String) {
        guard let button = statusItem.button else { return }
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "CmdX") {
            let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let configured = image.withSymbolConfiguration(config) ?? image
            configured.isTemplate = true
            button.image = configured
        }
        if let titleBadge {
            button.title = " \(titleBadge)"
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }
        button.toolTip = tooltip
    }

    // MARK: - Actions

    @objc private func clearPendingCut() {
        coordinator.clearCutState()
    }

    @objc private func togglePause() {
        coordinator.setPaused(!coordinator.isPaused)
    }

    @objc private func toggleHUD() {
        let next = !UserDefaults.standard.bool(forKey: DefaultsKey.showHUD)
        UserDefaults.standard.set(next, forKey: DefaultsKey.showHUD)
        updateUI()
    }

    @objc private func toggleSound() {
        let next = !UserDefaults.standard.bool(forKey: DefaultsKey.playSound)
        UserDefaults.standard.set(next, forKey: DefaultsKey.playSound)
        updateUI()
    }

    @objc private func openAccessibilitySettings() {
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func restartService() {
        NSApp.terminate(nil)
    }

    @objc private func handleActivateExistingInstance() {
        if !AXIsProcessTrusted() {
            openAccessibilitySettings()
        } else {
            hudWindow.show(message: "CmdX is already running", symbolName: "scissors")
        }
    }

    @objc private func handleAccessibilityChangedNotification() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            let nowTrusted = AXIsProcessTrusted()
            if nowTrusted != self.lastTrustedState {
                self.handleTrustStateChanged(trusted: nowTrusted)
            }
        }
    }
}
