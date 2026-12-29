//
//  SelectedTextReader.swift
//  BarPilot
//
//  Read-only Accessibility selected text & screen-bounds reader for the frontmost
//  focused UI element. Never simulates Cmd+C and never modifies the system clipboard.
//

import AppKit
import ApplicationServices

struct SelectedTextSnapshot: Equatable {
    let text: String
    let screenRect: CGRect?
}

enum SelectedTextReader {
    private static let axTimeoutSeconds: Float = 0.5

    static func readFrontmostSelection() -> SelectedTextSnapshot? {
        guard AXIsProcessTrusted() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, axTimeoutSeconds)

        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focusedElement = focusedRef else {
            return nil
        }
        guard CFGetTypeID(focusedElement) == AXUIElementGetTypeID() else {
            return nil
        }

        let axElement = unsafeDowncast(focusedElement as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(axElement, axTimeoutSeconds)

        // Never read from sensitive/password apps even when focused via a floating panel or sheet.
        var pid: pid_t = 0
        if AXUIElementGetPid(axElement, &pid) == .success,
           pid > 0,
           let ownerApp = NSRunningApplication(processIdentifier: pid),
           SensitiveAppGuard.blockedAppName(
               bundleIdentifier: ownerApp.bundleIdentifier,
               localizedName: ownerApp.localizedName
           ) != nil {
            return nil
        }

        // Never read from secure password text fields in any application.
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axElement, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String,
           subrole == (kAXSecureTextFieldSubrole as String) {
            return nil
        }

        var selectedRef: CFTypeRef?
        let textStatus = AXUIElementCopyAttributeValue(
            axElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        )
        guard textStatus == .success, let selected = selectedRef as? String else {
            return nil
        }
        guard !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let rect = readSelectionBounds(from: axElement)
        return SelectedTextSnapshot(text: selected, screenRect: rect)
    }

    private static func readSelectionBounds(from element: AXUIElement) -> CGRect? {
        var rangeRef: CFTypeRef?
        let rangeStatus = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        )
        guard rangeStatus == .success, let rangeValue = rangeRef else {
            return nil
        }

        var boundsRef: CFTypeRef?
        let boundsStatus = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &boundsRef
        )
        guard boundsStatus == .success,
              let boundsValue = boundsRef,
              CFGetTypeID(boundsValue) == AXValueGetTypeID() else {
            return nil
        }

        let axValue = unsafeDowncast(boundsValue as AnyObject, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else {
            return nil
        }

        var quartzRect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &quartzRect) else {
            return nil
        }

        let primaryHeight = primaryScreenHeight()
        guard let converted = convertQuartzRectToAppKit(quartzRect, primaryScreenHeight: primaryHeight),
              NSScreen.screens.contains(where: { $0.frame.intersects(converted) }) else {
            return nil
        }
        return converted
    }

    private static func primaryScreenHeight() -> CGFloat {
        if let primary = NSScreen.screens.first(where: { $0.frame.origin == .zero }) {
            return primary.frame.height
        }
        return NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 0
    }

    /// Converts an Accessibility/Quartz global rect (top-left origin) into AppKit screen
    /// coordinates (bottom-left origin relative to the primary display).
    static func convertQuartzRectToAppKit(_ quartzRect: CGRect, primaryScreenHeight: CGFloat) -> CGRect? {
        guard quartzRect.origin.x.isFinite,
              quartzRect.origin.y.isFinite,
              quartzRect.width.isFinite,
              quartzRect.height.isFinite,
              quartzRect.width > 0,
              quartzRect.height > 0,
              primaryScreenHeight > 0 else {
            return nil
        }
        let appKitY = primaryScreenHeight - quartzRect.origin.y - quartzRect.height
        return CGRect(x: quartzRect.origin.x, y: appKitY, width: quartzRect.width, height: quartzRect.height)
    }
}
