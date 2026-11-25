import AppKit
import ApplicationServices
import SpeakApp

/// Reads the text around the cursor of the focused text field via the Accessibility API so a
/// dictation can be spliced in with correct spacing. Many apps (especially Electron and web
/// views) don't expose this; callers must treat `nil` as "unknown".
final class LiveFocusReader: FocusReader {
    func frontmostApp() -> FrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        return FrontApp(name: app.localizedName, bundleID: app.bundleIdentifier, processID: app.processIdentifier)
    }

    func surroundingsOfCursor() -> TextSurroundings? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else { return nil }
        let element = focusedRef as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.15)

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &selection) else { return nil }

        var fullValue: NSString?
        func character(at location: Int) -> Character? {
            guard location >= 0 else { return nil }
            var range = CFRange(location: location, length: 1)
            if let axRange = AXValueCreate(.cfRange, &range) {
                var out: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, axRange, &out) == .success,
                   let string = out as? String {
                    return string.first
                }
            }
            if fullValue == nil {
                var valueRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
                   let string = valueRef as? String {
                    fullValue = string as NSString
                }
            }
            guard let fullValue, location < fullValue.length else { return nil }
            return (fullValue.substring(with: fullValue.rangeOfComposedCharacterSequence(at: location)) as String).first
        }

        let before = selection.location > 0 ? character(at: selection.location - 1) : nil
        let after = character(at: selection.location + selection.length)
        return TextSurroundings(before: before, after: after)
    }
}
