import AppKit
import CoreGraphics
import SpeakApp
import SpeakCore

/// Watches the keyboard system-wide with a Quartz event tap (needs Accessibility permission).
/// Events are never modified; only Esc is swallowed while a dictation is in progress.
final class HotkeyMonitor: HotkeySource {
    /// Stamped on the ⌘V events we synthesise so we don't react to our own paste.
    static let syntheticEventMarker: Int64 = 0x5350_4B45 // "SPKE"

    var trigger: TriggerKey {
        didSet { triggerIsDown = false }
    }
    /// Called on the main thread for every relevant key event. Return `true` to swallow the event.
    var handler: ((HotkeyInput) -> Bool)?
    var onInterrupted: ((_ triggerStillDown: Bool) -> Void)?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var triggerIsDown = false

    var isRunning: Bool { tap != nil }

    init(trigger: TriggerKey) {
        self.trigger = trigger
    }

    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: hotkeyTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.runLoopSource = source
        Log.info("Keyboard event tap started (trigger: \(trigger.rawValue))")
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
        triggerIsDown = false
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            // A key-up may have been missed while the tap was off: report whether the key is
            // still held, read from the current keyboard state.
            let stillDown = trigger.isDown(flags: CGEventSource.flagsState(.combinedSessionState))
            triggerIsDown = stillDown
            DispatchQueue.main.async { [weak self] in self?.onInterrupted?(stillDown) }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticEventMarker else { break }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == trigger.keyCode {
                let down = trigger.isDown(flags: event.flags)
                if down != triggerIsDown {
                    triggerIsDown = down
                    _ = handler?(down ? .triggerDown : .triggerUp)
                }
            }

        case .keyDown:
            guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticEventMarker else { break }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == 53 { // Esc
                if handler?(.escape) == true { return nil }
            } else {
                _ = handler?(.otherKey)
            }

        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }
}

private func hotkeyTapCallback(proxy: CGEventTapProxy,
                               type: CGEventType,
                               event: CGEvent,
                               refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return monitor.handle(type: type, event: event)
}
