import Foundation

public enum ActivationMode: String, Codable, CaseIterable, Sendable {
    /// Hold the key to talk, release to insert. Double-tap to talk hands-free; tap again to finish.
    case holdOrDoubleTap
    /// Tap once to start, tap again to finish.
    case toggle

    public var label: String {
        switch self {
        case .holdOrDoubleTap: return "Hold to talk · double-tap for hands-free"
        case .toggle: return "Tap to start · tap again to finish"
        }
    }
}

public enum HotkeyInput: Equatable, Sendable {
    case triggerDown
    case triggerUp
    /// Any other key pressed (the trigger is being used as part of a shortcut).
    case otherKey
    case escape
}

public enum HotkeyAction: Equatable, Sendable {
    case none
    case start(handsFree: Bool)
    case stop
    /// User cancelled (Esc): drop the recording and tell them.
    case cancel
    /// Accidental tap or shortcut: drop the recording silently.
    case discard
}

/// Pure push-to-talk / hands-free state machine. All timing decisions live here so they can be
/// unit-tested without a keyboard.
public struct HotkeyStateMachine: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case holding(since: TimeInterval)
        case handsFree(ignoreNextUp: Bool)
        case stopping
    }

    public private(set) var state: State = .idle
    public var mode: ActivationMode
    /// Presses shorter than this are taps, not dictation.
    public var minimumHold: TimeInterval
    /// Two taps within this window switch to hands-free mode.
    public var doubleTapWindow: TimeInterval
    private var lastTapAt: TimeInterval?

    public init(mode: ActivationMode = .holdOrDoubleTap, minimumHold: TimeInterval = 0.3, doubleTapWindow: TimeInterval = 0.4) {
        self.mode = mode
        self.minimumHold = minimumHold
        self.doubleTapWindow = doubleTapWindow
    }

    public var isActive: Bool { state != .idle }

    /// Returns the action to perform and whether the key event should be swallowed.
    public mutating func handle(_ input: HotkeyInput, at time: TimeInterval) -> (action: HotkeyAction, swallow: Bool) {
        switch (input, state) {
        case (.triggerDown, .idle):
            if mode == .toggle {
                state = .handsFree(ignoreNextUp: true)
                return (.start(handsFree: true), false)
            }
            if let last = lastTapAt, time - last <= doubleTapWindow {
                lastTapAt = nil
                state = .handsFree(ignoreNextUp: true)
                return (.start(handsFree: true), false)
            }
            state = .holding(since: time)
            return (.start(handsFree: false), false)

        case (.triggerDown, .handsFree(ignoreNextUp: false)):
            // Finish on key-up so the trigger isn't still held when we paste.
            state = .stopping
            return (.none, false)

        case (.triggerDown, _):
            return (.none, false)

        case (.triggerUp, .holding(let since)):
            state = .idle
            if time - since < minimumHold {
                lastTapAt = time
                return (.discard, false)
            }
            lastTapAt = nil
            return (.stop, false)

        case (.triggerUp, .handsFree(ignoreNextUp: true)):
            state = .handsFree(ignoreNextUp: false)
            return (.none, false)

        case (.triggerUp, .stopping):
            state = .idle
            return (.stop, false)

        case (.triggerUp, _):
            return (.none, false)

        case (.otherKey, .holding):
            state = .idle
            lastTapAt = nil
            return (.discard, false)

        case (.otherKey, .idle):
            lastTapAt = nil
            return (.none, false)

        case (.otherKey, _):
            return (.none, false)

        case (.escape, .idle):
            return (.none, false)

        case (.escape, _):
            state = .idle
            lastTapAt = nil
            return (.cancel, true)
        }
    }

    /// Start hands-free dictation from somewhere other than the hotkey (menu bar, URL scheme).
    public mutating func beginHandsFree() {
        state = .handsFree(ignoreNextUp: false)
        lastTapAt = nil
    }

    /// Forget any in-flight press (recording ended for an external reason).
    public mutating func reset() {
        state = .idle
        lastTapAt = nil
    }
}
