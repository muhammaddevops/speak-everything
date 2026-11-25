import CoreGraphics

/// The key that is held (or tapped) to dictate. Only modifier keys are offered: they can be
/// held without typing anything, which is what makes push-to-talk work in every app.
public enum TriggerKey: String, CaseIterable, Codable, Identifiable {
    case fn
    case rightOption
    case rightCommand
    case rightControl
    case rightShift
    case leftOption
    case leftControl

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .fn: return "fn / 🌐 Globe"
        case .rightOption: return "Right ⌥ Option"
        case .rightCommand: return "Right ⌘ Command"
        case .rightControl: return "Right ⌃ Control"
        case .rightShift: return "Right ⇧ Shift"
        case .leftOption: return "Left ⌥ Option"
        case .leftControl: return "Left ⌃ Control"
        }
    }

    public var shortLabel: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "right ⌥"
        case .rightCommand: return "right ⌘"
        case .rightControl: return "right ⌃"
        case .rightShift: return "right ⇧"
        case .leftOption: return "left ⌥"
        case .leftControl: return "left ⌃"
        }
    }

    /// Virtual key code reported in `flagsChanged` events.
    public var keyCode: Int64 {
        switch self {
        case .fn: return 63
        case .rightOption: return 61
        case .rightCommand: return 54
        case .rightControl: return 62
        case .rightShift: return 60
        case .leftOption: return 58
        case .leftControl: return 59
        }
    }

    /// Device-dependent flag bit (NX_DEVICE*KEYMASK) so left and right keys are told apart.
    private var deviceMask: UInt64 {
        switch self {
        case .fn: return CGEventFlags.maskSecondaryFn.rawValue
        case .rightOption: return 0x0000_0040
        case .rightCommand: return 0x0000_0010
        case .rightControl: return 0x0000_2000
        case .rightShift: return 0x0000_0004
        case .leftOption: return 0x0000_0020
        case .leftControl: return 0x0000_0001
        }
    }

    public func isDown(flags: CGEventFlags) -> Bool {
        flags.rawValue & deviceMask != 0
    }
}
