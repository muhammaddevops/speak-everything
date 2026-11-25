import Foundation

/// Makes text safe to paste: no control characters or terminal escape codes, and no line
/// breaks when the target is a terminal, where a newline runs the line as a command.
public enum TextSafety {
    /// Terminal apps by bundle identifier.
    public static let terminalBundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "dev.warp.Warp", "net.kovidgoyal.kitty", "io.alacritty", "org.alacritty", "com.github.wez.wezterm",
        "co.zeit.hyper", "com.raphaelamorim.rio", "org.tabby", "com.termius-dmg.mac",
    ]

    public static func isTerminal(_ bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return terminalBundleIDs.contains(bundleID)
    }

    /// Removes terminal escape sequences, C0/C1 control characters (except tab and newline) and
    /// bidirectional overrides, which can make pasted text read differently from what it does.
    /// Keeps zero-width joiners, which Persian, Urdu and emoji need.
    public static func removeControlCharacters(_ text: String) -> String {
        var t = text
        // OSC (ESC ] … BEL or ESC \), CSI (ESC [ …), then any other two-character escape.
        t = t.replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)?", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\u{1B}\\[[0-?]*[ -/]*[@-~]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\u{1B}[@-_]?", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var scalars = String.UnicodeScalarView()
        for scalar in t.unicodeScalars where !isUnsafe(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A: return false                 // tab, newline
        case 0x00...0x1F, 0x7F...0x9F: return true    // C0, DEL, C1 (includes the 8-bit CSI)
        case 0x202A...0x202E, 0x2066...0x2069: return true // bidi embeddings, overrides, isolates
        case 0xFEFF: return true
        default: return false
        }
    }

    /// What actually gets pasted into the app with `bundleID`.
    public static func prepareForPaste(_ text: String, bundleID: String?) -> String {
        var t = removeControlCharacters(text)
        if isTerminal(bundleID) {
            t = t.replacingOccurrences(of: "[ \\t]*\\n+[ \\t]*", with: " ", options: .regularExpression)
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t
    }
}
