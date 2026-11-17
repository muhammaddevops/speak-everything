import AppKit
import ApplicationServices
import AVFoundation

enum Permissions {
    static var microphoneStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    static var microphoneGranted: Bool { microphoneStatus == .authorized }

    static func requestMicrophone(_ completion: @escaping (Bool) -> Void) {
        switch microphoneStatus {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            openPrivacyPane("Privacy_Microphone")
            completion(false)
        }
    }

    /// Needed to listen for the hotkey everywhere and to paste into other apps.
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            openPrivacyPane("Privacy_Accessibility")
        }
    }

    static var allGranted: Bool { microphoneGranted && accessibilityGranted }

    /// macOS shows the emoji picker or switches input source when 🌐 is pressed, unless
    /// System Settings › Keyboard › "Press 🌐 key to" is set to "Do Nothing".
    static var globeKeyDoesNothing: Bool {
        let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (value as? NSNumber)?.intValue == 0
    }

    static func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    static func openPrivacyPane(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
