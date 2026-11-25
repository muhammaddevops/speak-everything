import AppKit
import SpeakApp
import SpeakCore

// Stand-ins for SpeakSystem used by the tests and the test host. None of them touch the
// keyboard, the microphone, the real clipboard or any permission, so nothing here can prompt.

/// A dictation key you press from code.
public final class FakeHotkeySource: HotkeySource {
    public var trigger: TriggerKey = .fn
    public var handler: ((HotkeyInput) -> Bool)?
    public var onInterrupted: ((_ triggerStillDown: Bool) -> Void)?
    public private(set) var isRunning = false
    /// What `start()` returns, like the real tap before Accessibility is allowed.
    public var canStart = true
    public private(set) var startAttempts = 0
    /// Events the controller asked to swallow.
    public private(set) var swallowed: [HotkeyInput] = []

    public init() {}

    @discardableResult
    public func start() -> Bool {
        startAttempts += 1
        isRunning = canStart
        return canStart
    }

    public func stop() { isRunning = false }

    @discardableResult
    public func send(_ input: HotkeyInput) -> Bool {
        let swallow = handler?(input) ?? false
        if swallow { swallowed.append(input) }
        return swallow
    }

    public func interrupt(triggerStillDown: Bool) { onInterrupted?(triggerStillDown) }
}

/// "Records" whatever samples were queued, so speech comes from files instead of the microphone.
public final class FakeAudioSource: AudioSource {
    public var onLevel: ((Float) -> Void)?
    public private(set) var isRecording = false
    public var nextSamples: [Float] = []
    public var failToStart: Error?
    public private(set) var starts = 0

    public init() {}

    public func start(deviceUID: String?) throws {
        if let failToStart { throw failToStart }
        starts += 1
        isRecording = true
    }

    @discardableResult
    public func stop() -> [Float] {
        guard isRecording else { return [] }
        isRecording = false
        return nextSamples
    }

    public func inputDevices() -> [AudioInputDevice] {
        [AudioInputDevice(id: "fake-mic", name: "Fake microphone")]
    }
}

/// Records each paste and what the clipboard held at that moment.
public final class RecordingKeyPoster: KeyPoster {
    public let pasteboard: NSPasteboard
    public private(set) var pastes: [String] = []
    public var onPaste: ((String) -> Void)?

    public init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    /// A busy app: ⌘V waits in its queue until `handlePendingPastes()`.
    public var busy = false
    private var pending = 0

    public func postPaste() {
        if busy {
            pending += 1
            return
        }
        read()
    }

    /// The busy app gets round to the ⌘V presses it was sent.
    public func handlePendingPastes() {
        while pending > 0 {
            pending -= 1
            read()
        }
    }

    private func read() {
        let text = pasteboard.string(forType: .string) ?? ""
        pastes.append(text)
        onPaste?(text)
    }
}

public final class FakeFocusReader: FocusReader {
    public var front: FrontApp? = FrontApp(name: "TextEdit", bundleID: "com.apple.TextEdit", processID: 4242)
    public var surroundings: TextSurroundings?
    /// Seconds to block in `surroundingsOfCursor`, to simulate a slow app.
    public var delay: TimeInterval = 0

    public init() {}

    public func frontmostApp() -> FrontApp? { front }

    public func surroundingsOfCursor() -> TextSurroundings? {
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return surroundings
    }
}

public final class FakePermissions: PermissionsProvider {
    public var microphoneStatus: MicrophoneStatus = .authorized
    public var accessibilityGranted = true
    public var globeKeyDoesNothing = true
    public private(set) var freshAccessibilityRequests = 0
    public private(set) var microphoneRequests = 0

    public init() {}

    public func requestMicrophone(_ completion: @escaping (Bool) -> Void) {
        microphoneRequests += 1
        completion(microphoneStatus == .authorized)
    }

    public func requestAccessibility() {}
    public func registerFreshAccessibilityEntry() { freshAccessibilityRequests += 1 }
    public func requestListenEventAccess() {}
}

public final class FakeLoginItem: LoginItemControl {
    public private(set) var isEnabled = false
    public init() {}
    public func setEnabled(_ enabled: Bool) throws { isEnabled = enabled }
}

/// A clock that only moves when told to. Work runs synchronously inside `advance(by:)`.
public final class ManualScheduler: Scheduler {
    private struct Item {
        let due: TimeInterval
        let order: Int
        let work: () -> Void
        let handle: ScheduledWork
    }

    public private(set) var now: TimeInterval = 1_000
    private var items: [Item] = []
    private var counter = 0

    public init() {}

    @discardableResult
    public func after(_ delay: TimeInterval, _ work: @escaping () -> Void) -> ScheduledWork {
        let handle = ScheduledWork()
        counter += 1
        items.append(Item(due: now + max(0, delay), order: counter, work: work, handle: handle))
        return handle
    }

    public func advance(by seconds: TimeInterval) {
        let target = now + seconds
        while let next = items.filter({ $0.due <= target }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
            items.removeAll { $0.order == next.order }
            now = max(now, next.due)
            if !next.handle.isCancelled { next.work() }
        }
        now = target
    }

    public var pendingCount: Int { items.filter { !$0.handle.isCancelled }.count }
}

/// A speech engine that returns fixed text, so tests don't need a 670 MB model.
public final class ScriptedEngine: TranscriptionEngine {
    public var displayName: String { "Scripted" }
    public var replies: [String]
    public private(set) var calls = 0

    public init(replies: [String]) {
        self.replies = replies
    }

    public func transcribe(_ samples: [Float], options: TranscriptionOptions) throws -> String {
        defer { calls += 1 }
        guard !replies.isEmpty else { return "" }
        return replies[min(calls, replies.count - 1)]
    }
}

public extension SystemServices {
    /// A full set of fakes around one private clipboard.
    static func fakes(scheduler: Scheduler = MainScheduler()) -> (SystemServices, FakeParts) {
        let parts = FakeParts()
        let services = SystemServices(hotkeys: parts.hotkeys, audio: parts.audio, pasteboard: parts.pasteboard,
                                      keyPoster: parts.keyPoster, focus: parts.focus,
                                      permissions: parts.permissions, loginItem: parts.loginItem,
                                      scheduler: scheduler)
        return (services, parts)
    }
}

public final class FakeParts {
    public let hotkeys = FakeHotkeySource()
    public let audio = FakeAudioSource()
    public let pasteboard = NSPasteboard.withUniqueName()
    public lazy var keyPoster = RecordingKeyPoster(pasteboard: pasteboard)
    public let focus = FakeFocusReader()
    public let permissions = FakePermissions()
    public let loginItem = FakeLoginItem()

    public init() {}

    deinit { pasteboard.releaseGlobally() }
}

/// A tone between two stretches of silence, which the voice detector counts as speech.
public func syntheticSpeech(seconds: Double = 1) -> [Float] {
    let rate = AudioProcessing.sampleRate
    let silence = [Float](repeating: 0, count: Int(rate))
    let tone = (0..<Int(seconds * rate)).map { 0.2 * sin(Float($0) * 2 * .pi * 220 / Float(rate)) }
    return silence + tone + silence
}
