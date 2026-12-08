import Cocoa
import ApplicationServices

enum FinderAXHelper {
    static let finderBundleIdentifier = "com.apple.finder"

    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String,
        kAXTextAreaRole as String,
        kAXComboBoxRole as String,
        kAXStaticTextRole as String,
        "AXSearchField",
        "AXSecureTextField",
        "AXWebArea"
    ]

    private static let textSubroles: Set<String> = [
        kAXSearchFieldSubrole as String,
        kAXSecureTextFieldSubrole as String
    ]

    /// Returns `true` when Finder is the active application and keyboard focus is NOT inside
    /// a text field, rename box, search field, or overlay panel (e.g. Spotlight/Raycast).
    static func isFinderFileContextActive(finderPID: pid_t) -> Bool {
        if isSystemFocusInNonFinderOverlay(finderPID: finderPID) {
            return false
        }

        let appElement = AXUIElementCreateApplication(finderPID)
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard err == .success, let focusedElement = focusedRef else {
            return false
        }

        let axElement = focusedElement as! AXUIElement
        return !isTextEditingElement(axElement)
    }

    /// Checks whether Finder's focused container explicitly reports zero selected items.
    /// Returns `false` if selection cannot be confirmed (fail-open so Column/Gallery views always work).
    static func hasConfirmedEmptySelection(finderPID: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(finderPID)
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard err == .success, let focusedRef else { return false }
        let focusedEl = focusedRef as! AXUIElement

        guard let role = stringAttribute(focusedEl, kAXRoleAttribute as CFString),
              role == kAXGroupRole as String ||
              role == kAXOutlineRole as String ||
              role == kAXTableRole as String ||
              role == kAXListRole as String else {
            return false
        }

        var checkedAny = false
        var hasSelection = false

        for attr in [kAXSelectedChildrenAttribute as CFString, kAXSelectedRowsAttribute as CFString] {
            var ref: CFTypeRef?
            let attrErr = AXUIElementCopyAttributeValue(focusedEl, attr, &ref)
            if attrErr == .success, let items = ref as? [AXUIElement] {
                checkedAny = true
                if !items.isEmpty {
                    hasSelection = true
                    break
                }
            }
        }

        return checkedAny && !hasSelection
    }

    private static func isSystemFocusInNonFinderOverlay(finderPID: pid_t) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedAppRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedApplicationAttribute as CFString,
            &focusedAppRef
        )
        guard err == .success, let appRef = focusedAppRef else {
            // System-wide AX may return kAXErrorCannotComplete in some sessions; rely on NSWorkspace check.
            return false
        }
        var focusedPID: pid_t = 0
        AXUIElementGetPid(appRef as! AXUIElement, &focusedPID)
        return focusedPID != 0 && focusedPID != finderPID
    }

    private static func isTextEditingElement(_ element: AXUIElement) -> Bool {
        if isAttributeSettable(element, kAXValueAttribute as CFString) ||
           isAttributeSettable(element, kAXSelectedTextAttribute as CFString) {
            return true
        }

        var selectedTextRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &selectedTextRef) == .success,
           let selectedText = selectedTextRef as? String,
           !selectedText.isEmpty {
            return true
        }

        var current: AXUIElement? = element
        for _ in 0..<4 {
            guard let el = current else { break }

            if let role = stringAttribute(el, kAXRoleAttribute as CFString),
               textRoles.contains(role) {
                return true
            }

            if let subrole = stringAttribute(el, kAXSubroleAttribute as CFString),
               textSubroles.contains(subrole) {
                return true
            }

            var parentRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef)
            if err == .success, let parentRef {
                current = (parentRef as! AXUIElement)
            } else {
                break
            }
        }

        return false
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: CFString) -> String? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard err == .success else { return nil }
        return value as? String
    }

    private static func isAttributeSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
        var settable: DarwinBoolean = false
        let err = AXUIElementIsAttributeSettable(element, attribute, &settable)
        return err == .success && settable.boolValue
    }
}
