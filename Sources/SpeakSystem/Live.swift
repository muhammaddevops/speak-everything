import AppKit
import SpeakApp

extension SystemServices {
    /// The real macOS implementations used by the app.
    /// The dictation key is set from the user's settings when the app starts.
    public static func live() -> SystemServices {
        SystemServices(hotkeys: HotkeyMonitor(trigger: .fn),
                       audio: AudioRecorder(),
                       pasteboard: .general,
                       keyPoster: LiveKeyPoster(),
                       focus: LiveFocusReader(),
                       permissions: LivePermissions(),
                       loginItem: LiveLoginItem())
    }
}
