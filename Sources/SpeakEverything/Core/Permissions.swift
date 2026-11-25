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
        case .denied:
            // Denied earlier, or the entry belongs to a build with a different signature.
            // The user just asked to allow it, so start over and ask again.
            resetOwnEntry("Microphone")
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    if !granted { openPrivacyPane("Privacy_Microphone") }
                    completion(granted)
                }
            }
        default:
            openPrivacyPane("Privacy_Microphone")
            completion(false)
        }
    }

    /// Needed to listen for the hotkey everywhere and to paste into other apps.
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        if !promptForAccessibility() {
            openPrivacyPane("Privacy_Accessibility")
        }
    }

    /// Called once at launch when the app isn't allowed. macOS ties the list entry to the
    /// signature of the build that created it: an entry from an earlier build still shows as
    /// switched on but doesn't apply to this one, and asking again just re-opens that dead entry.
    /// Not allowed means any entry is off or dead, so replace it with a fresh one for this build.
    /// This must happen before the first prompt in this process, never after it.
    static func registerFreshAccessibilityEntry() {
        resetOwnEntry("Accessibility")
        promptForAccessibility()
    }

    /// Shows macOS's own "would like to control this computer" box, which also puts the app in
    /// the Accessibility list so there's an entry to switch on. Returns whether it's already allowed.
    @discardableResult
    static func promptForAccessibility() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// Removes this app's own entry for one privacy service (never other apps' entries).
    @discardableResult
    static func resetOwnEntry(_ service: String) -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, bundleID]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            Log.error("Could not reset \(service) permission: \(error.localizedDescription)")
            return false
        }
        let ok = process.terminationStatus == 0
        Log.info(ok ? "Cleared any old \(service) permission entry" : "Resetting \(service) permission failed (\(process.terminationStatus))")
        return ok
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
