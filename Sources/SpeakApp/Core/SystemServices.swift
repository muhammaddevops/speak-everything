import AppKit
import SpeakCore

// Everything SpeakApp needs from macOS that could show a permission prompt or reach into other
// apps goes through these protocols. The real implementations live in SpeakSystem; tests and
// the test host pass fakes, which is what keeps automated tests free of permission prompts.

/// Watches the dictation key system-wide.
public protocol HotkeySource: AnyObject {
    var trigger: TriggerKey { get set }
    /// Called for every relevant key event, possibly off the main thread. Return `true` to
    /// swallow the event (only Esc while dictating is ever swallowed).
    var handler: ((HotkeyInput) -> Bool)? { get set }
    /// Called on the main thread when macOS turned the tap off and back on, with whether the
    /// dictation key is still held. A key-up may have been missed in between.
    var onInterrupted: ((_ triggerStillDown: Bool) -> Void)? { get set }
    var isRunning: Bool { get }
    @discardableResult func start() -> Bool
    func stop()
}

/// Captures speech as 16 kHz mono samples.
public protocol AudioSource: AnyObject {
    /// Called on the main thread with a 0…1 level for the waveform.
    var onLevel: ((Float) -> Void)? { get set }
    var isRecording: Bool { get }
    func start(deviceUID: String?) throws
    @discardableResult func stop() -> [Float]
    func inputDevices() -> [AudioInputDevice]
}

public struct AudioInputDevice: Identifiable, Hashable, Sendable {
    public let id: String // CoreAudio device UID (stable across reboots)
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Sends the paste shortcut to the focused app.
public protocol KeyPoster: AnyObject {
    func postPaste()
}

public struct TextSurroundings: Equatable, Sendable {
    public var before: Character?
    public var after: Character?

    public init(before: Character?, after: Character?) {
        self.before = before
        self.after = after
    }
}

public struct FrontApp: Equatable, Sendable {
    public var name: String?
    public var bundleID: String?
    public var processID: pid_t

    public init(name: String?, bundleID: String?, processID: pid_t) {
        self.name = name
        self.bundleID = bundleID
        self.processID = processID
    }
}

/// Reads which app is in front and the characters around its cursor.
public protocol FocusReader: AnyObject {
    func frontmostApp() -> FrontApp?
    func surroundingsOfCursor() -> TextSurroundings?
}

public enum MicrophoneStatus: Sendable {
    case notDetermined
    case denied
    case restricted
    case authorized
}

public protocol PermissionsProvider: AnyObject {
    var microphoneStatus: MicrophoneStatus { get }
    var accessibilityGranted: Bool { get }
    /// Whether System Settings › Keyboard › "Press 🌐 key to" is "Do Nothing".
    var globeKeyDoesNothing: Bool { get }
    func requestMicrophone(_ completion: @escaping (Bool) -> Void)
    func requestAccessibility()
    /// Replaces a stale Accessibility entry left by an earlier build and asks again.
    func registerFreshAccessibilityEntry()
    func requestListenEventAccess()
}

extension PermissionsProvider {
    var microphoneGranted: Bool { microphoneStatus == .authorized }
    var allGranted: Bool { microphoneGranted && accessibilityGranted }
}

/// "Launch at login". Registering adds a login item and macOS shows a notification about it.
public protocol LoginItemControl: AnyObject {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

/// Time and delayed work, so tests can run on a virtual clock.
public protocol Scheduler: AnyObject {
    /// Monotonic seconds.
    var now: TimeInterval { get }
    /// Runs `work` on the main thread after `delay` seconds unless cancelled first.
    @discardableResult func after(_ delay: TimeInterval, _ work: @escaping () -> Void) -> ScheduledWork
}

public final class ScheduledWork {
    private let onCancel: () -> Void
    public private(set) var isCancelled = false

    public init(onCancel: @escaping () -> Void = {}) {
        self.onCancel = onCancel
    }

    public func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        onCancel()
    }
}

public final class MainScheduler: Scheduler {
    public init() {}

    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @discardableResult
    public func after(_ delay: TimeInterval, _ work: @escaping () -> Void) -> ScheduledWork {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return ScheduledWork { item.cancel() }
    }
}

public struct SystemServices {
    public var hotkeys: HotkeySource
    public var audio: AudioSource
    /// The clipboard to paste through. Tests pass a private `NSPasteboard.withUniqueName()`.
    public var pasteboard: NSPasteboard
    public var keyPoster: KeyPoster
    public var focus: FocusReader
    public var permissions: PermissionsProvider
    public var loginItem: LoginItemControl
    public var scheduler: Scheduler

    public init(hotkeys: HotkeySource, audio: AudioSource, pasteboard: NSPasteboard, keyPoster: KeyPoster,
                focus: FocusReader, permissions: PermissionsProvider, loginItem: LoginItemControl,
                scheduler: Scheduler = MainScheduler()) {
        self.hotkeys = hotkeys
        self.audio = audio
        self.pasteboard = pasteboard
        self.keyPoster = keyPoster
        self.focus = focus
        self.permissions = permissions
        self.loginItem = loginItem
        self.scheduler = scheduler
    }
}

/// Where the app keeps its data, and whether it shows any UI.
public struct AppOptions {
    public var defaults: UserDefaults
    public var dataDirectory: URL
    public var modelsDirectory: URL
    public var logDirectory: URL
    /// No menu bar item, windows or single-instance hand-off. Used by the test host.
    public var headless: Bool

    public init(defaults: UserDefaults, dataDirectory: URL, modelsDirectory: URL, logDirectory: URL, headless: Bool) {
        self.defaults = defaults
        self.dataDirectory = dataDirectory
        self.modelsDirectory = modelsDirectory
        self.logDirectory = logDirectory
        self.headless = headless
    }

    public static var standard: AppOptions {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppOptions(defaults: .standard,
                          dataDirectory: support.appendingPathComponent("SpeakEverything", isDirectory: true),
                          modelsDirectory: ModelCatalog.modelsDirectory,
                          logDirectory: library.appendingPathComponent("Logs", isDirectory: true),
                          headless: false)
    }
}

public enum SpeakApp {
    /// Posted once the app has started up. Used by the test host.
    public static let didLaunchNotification = Notification.Name("SpeakEverythingDidLaunch")
    /// Posted after every dictation. `userInfo["outcome"]` is "pasted", "copied" or "nothing" and
    /// `userInfo["note"]` says why nothing was typed. Never carries the dictated text.
    public static let dictationFinishedNotification = Notification.Name("SpeakEverythingDictationFinished")

    /// Runs the app until it quits.
    public static func run(services: SystemServices, options: AppOptions = .standard) -> Never {
        Log.configure(directory: options.logDirectory)
        let app = NSApplication.shared
        let delegate = AppDelegate(services: services, options: options)
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
        exit(0)
    }

    /// Renders the overlay states and the main windows to PNG files (used for the README).
    /// Only the test host calls this, with fake services and sample data, so screenshots can
    /// never show your real history or settings.
    @MainActor
    public static func renderSnapshots(to directory: URL, services: SystemServices, options: AppOptions) {
        Log.configure(directory: options.logDirectory)
        Snapshots.render(to: directory, services: services, options: options)
    }
}

/// Links into System Settings. Opening a URL never shows a permission prompt.
enum SystemSettingsLinks {
    static func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }
}
