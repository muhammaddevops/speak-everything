import AppKit
import CoreGraphics
import SpeakApp
import SpeakCore

/// Watches the keyboard system-wide with a Quartz event tap (needs Accessibility permission).
/// Events are never modified; only Esc is swallowed while a dictation is in progress.
///
/// The tap runs on its own thread. Every key press on the Mac waits for this callback, so it
/// must never queue behind the app's main thread, which can be busy (reading a big text field,
/// snapshotting the clipboard, quitting).
final class HotkeyMonitor: HotkeySource {
    /// Stamped on the ⌘V events we synthesise so we don't react to our own paste.
    static let syntheticEventMarker: Int64 = 0x5350_4B45 // "SPKE"

    private let lock = NSLock()
    private var _trigger: TriggerKey
    private var _handler: ((HotkeyInput) -> Bool)?
    private var triggerIsDown = false // only touched on the tap thread, or under `lock`

    var trigger: TriggerKey {
        get { lock.lock(); defer { lock.unlock() }; return _trigger }
        set { lock.lock(); _trigger = newValue; triggerIsDown = false; lock.unlock() }
    }

    var handler: ((HotkeyInput) -> Bool)? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    var onInterrupted: ((_ triggerStillDown: Bool) -> Void)?

    // Main thread only.
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapRunLoop: CFRunLoop?

    var isRunning: Bool { tap != nil }

    init(trigger: TriggerKey) {
        _trigger = trigger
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
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)!
        let ready = DispatchSemaphore(value: 0)
        var runLoop: CFRunLoop?
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(runLoop, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "SpeakEverything keyboard tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        self.tap = tap
        self.runLoopSource = source
        self.tapRunLoop = runLoop
        Log.info("Keyboard event tap started on its own thread (trigger: \(trigger.rawValue))")
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tapRunLoop {
            if let runLoopSource { CFRunLoopRemoveSource(tapRunLoop, runLoopSource, .commonModes) }
            CFRunLoopStop(tapRunLoop)
        }
        tap = nil
        runLoopSource = nil
        tapRunLoop = nil
        lock.lock(); triggerIsDown = false; lock.unlock()
    }

    /// Runs on the tap thread.
    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        lock.lock()
        let trigger = _trigger
        let handler = _handler
        lock.unlock()

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            DispatchQueue.main.async { [weak self] in
                if let tap = self?.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            }
            // A key-up may have been missed while the tap was off: report whether the key is
            // still held, read from the current keyboard state.
            let stillDown = trigger.isDown(flags: CGEventSource.flagsState(.combinedSessionState))
            lock.lock(); triggerIsDown = stillDown; lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onInterrupted?(stillDown) }
            return Unmanaged.passUnretained(event)

        case .flagsChanged:
            guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticEventMarker else { break }
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            if keyCode == trigger.keyCode {
                let down = trigger.isDown(flags: event.flags)
                lock.lock()
                let changed = down != triggerIsDown
                if changed { triggerIsDown = down }
                lock.unlock()
                if changed { _ = handler?(down ? .triggerDown : .triggerUp) }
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
