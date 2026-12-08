import Cocoa
import Carbon
import ApplicationServices

protocol CutCoordinatorDelegate: AnyObject {
    func cutCoordinatorDidUpdateState(_ coordinator: CutCoordinator)
}

final class CutCoordinator {
    weak var delegate: CutCoordinatorDelegate?

    private(set) var isPaused: Bool = false
    private(set) var isTapActive: Bool = false
    private(set) var isCutPending: Bool = false
    private(set) var cutItemNames: [String] = []

    var onHUDMessage: ((_ message: String, _ symbolName: String) -> Void)?
    var onPlaySound: ((_ isCut: Bool) -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private(set) var xKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_X)
    private(set) var cKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_C)
    private(set) var vKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V)

    private var cutChangeCount: Int = -1
    private var awaitingCopyVerification: Bool = false
    private var preCopyChangeCount: Int = -1
    private var cutAttemptToken: UInt64 = 0
    private var pasteboardWatchTimer: Timer?

    private var suppressedXKeyDown: Bool = false
    private var suppressedVKeyDown: Bool = false

    static let syntheticUserData: Int64 = 0x434D4458 // "CMDX"

    init() {
        refreshKeyCodes()
        registerObservers()
    }

    deinit {
        stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    static func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] \(message)")
        fflush(stdout)
    }

    @discardableResult
    func start() -> Bool {
        guard AXIsProcessTrusted() else {
            Self.log("start() skipped: AXIsProcessTrusted() is false")
            stop()
            return false
        }

        if let tap = eventTap {
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            isTapActive = CGEvent.tapIsEnabled(tap: tap)
            Self.log("Event tap already exists; enabled=\(isTapActive)")
            delegate?.cutCoordinatorDidUpdateState(self)
            return isTapActive
        }

        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { proxy, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let coordinator = Unmanaged<CutCoordinator>.fromOpaque(refcon).takeUnretainedValue()
                return coordinator.handleCGEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: userInfo
        ) else {
            isTapActive = false
            Self.log("ERROR: CGEvent.tapCreate returned nil despite AXIsProcessTrusted() == true")
            delegate?.cutCoordinatorDidUpdateState(self)
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isTapActive = CGEvent.tapIsEnabled(tap: tap)
        Self.log("Event tap started; enabled=\(self.isTapActive) keyCodes(x=\(xKeyCode), c=\(cKeyCode), v=\(vKeyCode))")
        delegate?.cutCoordinatorDidUpdateState(self)
        return self.isTapActive
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        isTapActive = false
        suppressedXKeyDown = false
        suppressedVKeyDown = false
        delegate?.cutCoordinatorDidUpdateState(self)
    }

    func ensureTapEnabled() {
        guard AXIsProcessTrusted() else {
            if eventTap != nil { stop() }
            return
        }
        if let tap = eventTap {
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                Self.log("Re-enabled event tap in watchdog")
            }
            let enabled = CGEvent.tapIsEnabled(tap: tap)
            if enabled != isTapActive {
                isTapActive = enabled
                delegate?.cutCoordinatorDidUpdateState(self)
            }
        } else {
            _ = start()
        }
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if paused {
            clearCutState(notify: false)
        }
        suppressedXKeyDown = false
        suppressedVKeyDown = false
        delegate?.cutCoordinatorDidUpdateState(self)
    }

    func clearCutState(notify: Bool = true) {
        cutAttemptToken &+= 1
        awaitingCopyVerification = false
        isCutPending = false
        cutChangeCount = -1
        cutItemNames = []
        pasteboardWatchTimer?.invalidate()
        pasteboardWatchTimer = nil
        if notify {
            delegate?.cutCoordinatorDidUpdateState(self)
        }
    }

    // MARK: - Event Handling

    private func handleCGEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Self.log("Event tap disabled (\(type.rawValue)); re-enabling")
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard type == .keyDown || type == .keyUp else {
            return Unmanaged.passUnretained(event)
        }

        if event.getIntegerValueField(.eventSourceUserData) == Self.syntheticUserData {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))

        // Swallow matching keyUp for events we suppressed and replaced synthetically.
        if type == .keyUp {
            if keyCode == xKeyCode && suppressedXKeyDown {
                suppressedXKeyDown = false
                return nil
            }
            if keyCode == vKeyCode && suppressedVKeyDown {
                suppressedVKeyDown = false
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard !isPaused else {
            return Unmanaged.passUnretained(event)
        }

        let relevantModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskControl, .maskAlternate]
        let activeModifiers = event.flags.intersection(relevantModifiers)
        guard activeModifiers == .maskCommand else {
            return Unmanaged.passUnretained(event)
        }

        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if keyCode == xKeyCode {
            if isAutoRepeat && suppressedXKeyDown {
                return nil
            }
            return handleCommandX(event: event)
        }

        if keyCode == vKeyCode {
            if isAutoRepeat && suppressedVKeyDown {
                return nil
            }
            return handleCommandV(event: event)
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleCommandX(event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let finderPID = frontmostFinderPID() else {
            return Unmanaged.passUnretained(event)
        }

        guard FinderAXHelper.isFinderFileContextActive(finderPID: finderPID) else {
            Self.log("Cmd+X in Finder skipped: text-editing or overlay context")
            return Unmanaged.passUnretained(event)
        }

        if FinderAXHelper.hasConfirmedEmptySelection(finderPID: finderPID) {
            Self.log("Cmd+X in Finder skipped: empty selection")
            return Unmanaged.passUnretained(event)
        }

        let pb = NSPasteboard.general
        preCopyChangeCount = pb.changeCount
        awaitingCopyVerification = true
        cutAttemptToken &+= 1
        let token = cutAttemptToken

        suppressedXKeyDown = true
        Self.log("Intercepted Cmd+X in Finder (preCopyCount=\(preCopyChangeCount)); synthesizing Cmd+C")

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Self.postSyntheticKeyShortcut(keyCode: self.cKeyCode, flags: .maskCommand)
            self.scheduleCopyVerification(token: token, attemptIndex: 0)
        }

        return nil
    }

    private func handleCommandV(event: CGEvent) -> Unmanaged<CGEvent>? {
        if awaitingCopyVerification && !isCutPending {
            let pb = NSPasteboard.general
            if pb.changeCount != preCopyChangeCount {
                let urls = readPasteboardFileURLs()
                if !urls.isEmpty {
                    isCutPending = true
                    cutChangeCount = pb.changeCount
                    cutItemNames = urls.map(\.lastPathComponent)
                    awaitingCopyVerification = false
                }
            }
        }

        guard isCutPending else {
            return Unmanaged.passUnretained(event)
        }

        let pb = NSPasteboard.general
        if pb.changeCount != cutChangeCount {
            Self.log("Pasteboard changed (\(pb.changeCount) != \(cutChangeCount)); clearing cut state")
            clearCutState()
            return Unmanaged.passUnretained(event)
        }

        guard let finderPID = frontmostFinderPID(),
              FinderAXHelper.isFinderFileContextActive(finderPID: finderPID) else {
            return Unmanaged.passUnretained(event)
        }

        let count = cutItemNames.count
        let summaryText: String
        if count == 1, let name = cutItemNames.first {
            summaryText = "Moved \"\(name)\""
        } else {
            summaryText = "Moved \(count) items"
        }

        clearCutState(notify: true)
        suppressedVKeyDown = true
        Self.log("Intercepted Cmd+V in Finder with pending cut; synthesizing Cmd+Option+V (\(summaryText))")

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            Self.postSyntheticKeyShortcut(
                keyCode: self.vKeyCode,
                flags: [.maskCommand, .maskAlternate]
            )
            self.onHUDMessage?(summaryText, "doc.on.clipboard")
            self.onPlaySound?(false)
        }

        return nil
    }

    static func buildSyntheticKeyEvents(
        keyCode: CGKeyCode,
        flags: CGEventFlags
    ) -> (down: CGEvent, up: CGEvent)? {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return nil
        }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: syntheticUserData)
        up.setIntegerValueField(.eventSourceUserData, value: syntheticUserData)
        return (down, up)
    }

    private static func postSyntheticKeyShortcut(keyCode: CGKeyCode, flags: CGEventFlags) {
        guard let pair = buildSyntheticKeyEvents(keyCode: keyCode, flags: flags) else {
            log("ERROR: Failed to construct synthetic CGEvent for keyCode=\(keyCode)")
            return
        }
        pair.down.post(tap: .cgSessionEventTap)
        pair.up.post(tap: .cgSessionEventTap)
    }

    // MARK: - Pasteboard Verification & Watching

    private func scheduleCopyVerification(token: UInt64, attemptIndex: Int) {
        let delays: [TimeInterval] = [0.025, 0.04, 0.06, 0.08, 0.12, 0.18]
        guard attemptIndex < delays.count else {
            if cutAttemptToken == token {
                awaitingCopyVerification = false
                Self.log("Copy verification timed out (changeCount stayed \(NSPasteboard.general.changeCount))")
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + delays[attemptIndex]) { [weak self] in
            guard let self, self.cutAttemptToken == token, self.awaitingCopyVerification else { return }
            let currentCount = NSPasteboard.general.changeCount
            if currentCount != self.preCopyChangeCount {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                    self?.finalizeCopyVerification(token: token)
                }
            } else {
                self.scheduleCopyVerification(token: token, attemptIndex: attemptIndex + 1)
            }
        }
    }

    private func finalizeCopyVerification(token: UInt64) {
        guard cutAttemptToken == token, awaitingCopyVerification else { return }
        awaitingCopyVerification = false

        let urls = readPasteboardFileURLs()
        guard !urls.isEmpty else {
            Self.log("Pasteboard updated after Cmd+X, but contained no file URLs")
            clearCutState()
            return
        }

        isCutPending = true
        cutChangeCount = NSPasteboard.general.changeCount
        cutItemNames = urls.map(\.lastPathComponent)
        startPasteboardWatchTimer()
        delegate?.cutCoordinatorDidUpdateState(self)

        Self.log("Armed cut for \(cutItemNames.count) item(s), changeCount=\(cutChangeCount)")

        let msg: String
        if cutItemNames.count == 1, let first = cutItemNames.first {
            msg = "Cut \"\(first)\" — ⌘V to move"
        } else {
            msg = "Cut \(cutItemNames.count) items — ⌘V to move"
        }
        onHUDMessage?(msg, "scissors")
        onPlaySound?(true)
    }

    private func startPasteboardWatchTimer() {
        pasteboardWatchTimer?.invalidate()
        pasteboardWatchTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isCutPending else {
                self.pasteboardWatchTimer?.invalidate()
                self.pasteboardWatchTimer = nil
                return
            }
            if NSPasteboard.general.changeCount != self.cutChangeCount {
                self.clearCutState()
            }
        }
    }

    private func readPasteboardFileURLs() -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        return NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    private func frontmostFinderPID() -> pid_t? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.bundleIdentifier == FinderAXHelper.finderBundleIdentifier else {
            return nil
        }
        return frontmost.processIdentifier
    }

    // MARK: - Keyboard Layout Mapping

    private func refreshKeyCodes() {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            xKeyCode = CGKeyCode(kVK_ANSI_X)
            cKeyCode = CGKeyCode(kVK_ANSI_C)
            vKeyCode = CGKeyCode(kVK_ANSI_V)
            return
        }

        let layoutData = unsafeBitCast(layoutPtr, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return }
        let keyboardLayout = UnsafePointer<UCKeyboardLayout>(OpaquePointer(bytes))
        let kbdType = UInt32(LMGetKbdType())

        var foundX: CGKeyCode?
        var foundC: CGKeyCode?
        var foundV: CGKeyCode?

        for code in 0..<128 {
            var deadKeyState: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length: Int = 0
            let status = UCKeyTranslate(
                keyboardLayout,
                UInt16(code),
                UInt16(kUCKeyActionDisplay),
                0,
                kbdType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &length,
                &chars
            )
            if status == noErr, length == 1 {
                let s = String(utf16CodeUnits: chars, count: 1).lowercased()
                switch s {
                case "x": foundX = CGKeyCode(code)
                case "c": foundC = CGKeyCode(code)
                case "v": foundV = CGKeyCode(code)
                default: break
                }
            }
        }

        xKeyCode = foundX ?? CGKeyCode(kVK_ANSI_X)
        cKeyCode = foundC ?? CGKeyCode(kVK_ANSI_C)
        vKeyCode = foundV ?? CGKeyCode(kVK_ANSI_V)
    }

    private func registerObservers() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleInputSourceChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleFinderTerminated(_:)),
            name: NSWorkspace.didTerminateApplicationNotification,
            object: nil
        )
    }

    @objc private func handleInputSourceChanged() {
        refreshKeyCodes()
    }

    @objc private func handleSystemWake() {
        ensureTapEnabled()
    }

    @objc private func handleFinderTerminated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == FinderAXHelper.finderBundleIdentifier else {
            return
        }
        suppressedXKeyDown = false
        suppressedVKeyDown = false
    }
}
