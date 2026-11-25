import AppKit
import ApplicationServices
import AVFoundation
import SpeakApp

final class LivePermissions: PermissionsProvider {
    var microphoneStatus: MicrophoneStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        default: return .denied
        }
    }

    func requestMicrophone(_ completion: @escaping (Bool) -> Void) {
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
            Self.resetOwnEntry("Microphone")
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async {
                    if !granted { Self.openPrivacyPane("Privacy_Microphone") }
                    completion(granted)
                }
            }
        case .restricted:
            Self.openPrivacyPane("Privacy_Microphone")
            completion(false)
        }
    }

    /// Needed to listen for the hotkey everywhere and to paste into other apps.
    var accessibilityGranted: Bool { AXIsProcessTrusted() }

    func requestAccessibility() {
        if !Self.promptForAccessibility() {
            Self.openPrivacyPane("Privacy_Accessibility")
        }
    }

    /// Called once at launch when the app isn't allowed. macOS ties the list entry to the
    /// signature of the build that created it: an entry from an earlier build still shows as
    /// switched on but doesn't apply to this one, and asking again just re-opens that dead entry.
    /// Not allowed means any entry is off or dead, so replace it with a fresh one for this build.
    /// This must happen before the first prompt in this process, never after it.
    func registerFreshAccessibilityEntry() {
        Self.resetOwnEntry("Accessibility")
        Self.promptForAccessibility()
    }

    func requestListenEventAccess() {
        _ = CGRequestListenEventAccess()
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

    /// macOS shows the emoji picker or switches input source when 🌐 is pressed, unless
    /// System Settings › Keyboard › "Press 🌐 key to" is set to "Do Nothing".
    var globeKeyDoesNothing: Bool {
        let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (value as? NSNumber)?.intValue == 0
    }

    static func openPrivacyPane(_ anchor: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}
