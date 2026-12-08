import Cocoa
import Carbon
import ApplicationServices

@main
struct CmdXTests {
    static func assertTrue(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        print("Running CmdX unit tests...")

        // 1. Verify FinderAXHelper against live Finder process
        if let finder = NSWorkspace.shared.runningApplications.first(where: {
            $0.bundleIdentifier == FinderAXHelper.finderBundleIdentifier
        }) {
            let active = FinderAXHelper.isFinderFileContextActive(finderPID: finder.processIdentifier)
            let emptySel = FinderAXHelper.hasConfirmedEmptySelection(finderPID: finder.processIdentifier)
            print("  Finder PID=\(finder.processIdentifier) fileContext=\(active) emptySel=\(emptySel)")
            assertTrue(active, "Finder AXGroup/AXList focus must be detected as file context (not text editing)")
            assertTrue(!FinderAXHelper.isFinderFileContextActive(finderPID: -1), "Invalid PID must fail safe (false)")
            assertTrue(!FinderAXHelper.hasConfirmedEmptySelection(finderPID: -1), "Invalid PID empty check must fail safe (false)")
        } else {
            print("  Finder not running; skipping live Finder PID assertion.")
        }

        // 2. Verify CutCoordinator state & pause lifecycle
        let coordinator = CutCoordinator()
        assertTrue(!coordinator.isPaused, "Should start unpaused")
        assertTrue(!coordinator.isCutPending, "Should start with no pending cut")
        assertTrue(coordinator.cutItemNames.isEmpty, "Should start with empty cutItemNames")

        coordinator.setPaused(true)
        assertTrue(coordinator.isPaused, "Should become paused")
        coordinator.setPaused(false)
        assertTrue(!coordinator.isPaused, "Should resume")
        coordinator.clearCutState(notify: false)
        assertTrue(!coordinator.isCutPending, "clearCutState leaves isCutPending false")

        // 3. Verify synthetic CGEvent generation triggers real Cocoa NSMenu shortcuts (including isAlternate)
        let app = NSApplication.shared
        class MenuTarget: NSObject {
            var copyCount = 0
            var pasteCount = 0
            var moveCount = 0
            @objc func onCopy(_ sender: Any?) { copyCount += 1 }
            @objc func onPaste(_ sender: Any?) { pasteCount += 1 }
            @objc func onMove(_ sender: Any?) { moveCount += 1 }
        }

        let target = MenuTarget()
        let mainMenu = NSMenu()
        let editRoot = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: "Edit")
        let copyItem = NSMenuItem(title: "Copy", action: #selector(MenuTarget.onCopy(_:)), keyEquivalent: "c")
        copyItem.keyEquivalentModifierMask = [.command]
        copyItem.target = target
        let pasteItem = NSMenuItem(title: "Paste", action: #selector(MenuTarget.onPaste(_:)), keyEquivalent: "v")
        pasteItem.keyEquivalentModifierMask = [.command]
        pasteItem.target = target
        let moveItem = NSMenuItem(title: "Move Items Here", action: #selector(MenuTarget.onMove(_:)), keyEquivalent: "v")
        moveItem.keyEquivalentModifierMask = [.command, .option]
        moveItem.isAlternate = true
        moveItem.target = target
        editMenu.addItem(copyItem)
        editMenu.addItem(pasteItem)
        editMenu.addItem(moveItem)
        editRoot.submenu = editMenu
        mainMenu.addItem(editRoot)
        app.mainMenu = mainMenu

        let copyEvents = CutCoordinator.buildSyntheticKeyEvents(keyCode: coordinator.cKeyCode, flags: .maskCommand)!
        assertTrue(copyEvents.down.getIntegerValueField(.eventSourceUserData) == CutCoordinator.syntheticUserData,
                   "Synthetic Cmd+C carries anti-loop userData tag")
        assertTrue(mainMenu.performKeyEquivalent(with: NSEvent(cgEvent: copyEvents.down)!),
                   "Synthetic Cmd+C must match NSMenu Copy")
        assertTrue(target.copyCount == 1, "Copy action should execute once")

        let moveEvents = CutCoordinator.buildSyntheticKeyEvents(
            keyCode: coordinator.vKeyCode,
            flags: [.maskCommand, .maskAlternate]
        )!
        assertTrue(moveEvents.down.getIntegerValueField(.eventSourceUserData) == CutCoordinator.syntheticUserData,
                   "Synthetic Cmd+Opt+V carries anti-loop userData tag")
        assertTrue(mainMenu.performKeyEquivalent(with: NSEvent(cgEvent: moveEvents.down)!),
                   "Synthetic Cmd+Opt+V must match isAlternate Move Items Here")
        assertTrue(target.moveCount == 1 && target.pasteCount == 0, "Move Items Here (not Paste) should execute")

        print("ALL TESTS PASSED")
    }
}
