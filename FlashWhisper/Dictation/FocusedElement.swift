//
//  FocusedElement.swift
//  FlashWhisper
//

import ApplicationServices
import Foundation

/// What has the keyboard in the app in front.
nonisolated enum FocusedElement {
    /// Roles that do nothing with pasted text. Anything not listed may still
    /// take it, like the cells of a spreadsheet or the canvas of a design app.
    private static let rolesWithoutText: Set<String> = [
        kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXSliderRole,
        kAXImageRole, kAXOutlineRole, kAXListRole, kAXBrowserRole, kAXToolbarRole, kAXTabGroupRole, kAXStaticTextRole,
        "AXLink", "AXWebArea",
    ]

    /// Whether it takes text, or `nil` when the app does not tell for certain.
    static var takesText: Bool? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        // An app that is busy must not hold up the insert.
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement

        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
              let role = role as? String
        else { return nil }
        var canSet: DarwinBoolean = false
        let isEditable = AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &canSet) == .success
            && canSet.boolValue
        return takesText(role: role, isEditable: isEditable)
    }

    static func takesText(role: String, isEditable: Bool) -> Bool? {
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: true
        // A page can be edited as a whole. A slider's value can be set too.
        case "AXWebArea" where isEditable: true
        case _ where rolesWithoutText.contains(role): false
        default: nil
        }
    }
}
