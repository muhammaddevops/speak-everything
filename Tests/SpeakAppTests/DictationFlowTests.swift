import AppKit
import XCTest
@testable import SpeakApp
import SpeakCore
import SpeakTestSupport

final class RecordingPresenter: FeedbackPresenter {
    private(set) var flashes: [String] = []
    private(set) var shown: [OverlayModel.Mode] = []
    func show(_ mode: OverlayModel.Mode) { shown.append(mode) }
    func flash(_ text: String, symbol: String, duration: TimeInterval) { flashes.append(text) }
    func hide() {}
    func pushLevel(_ level: Float) {}
}

/// Runs the real DictationController with fakes, a scripted engine and a manual clock.
final class DictationHarness {
    let clock = ManualScheduler()
    let services: SystemServices
    let parts: FakeParts
    let settings: AppSettings
    let history: HistoryStore
    let engine: ScriptedEngine
    let presenter = RecordingPresenter()
    let controller: DictationController
    let dir: URL
    private let suite: String
    private(set) var outcomes: [DictationController.Outcome] = []

    init(replies: [String] = ["Hello there."], configure: (AppSettings) -> Void = { _ in }) {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        suite = "speakeverything.tests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.playSounds = false
        configure(settings)
        // A sparse file of the right size counts as installed; the checksum check is stubbed.
        let model = settings.selectedModel
        let file = ModelCatalog.localURL(for: model, in: dir)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let handle = try! FileHandle(forWritingTo: file)
        try! handle.truncate(atOffset: UInt64(model.sizeBytes))
        try! handle.close()

        (services, parts) = SystemServices.fakes(scheduler: clock)
        engine = ScriptedEngine(replies: replies)
        let engine = engine
        let host = EngineHost(modelsDirectory: dir, loader: { _, _ in engine }, warmUp: { _ in },
                              checksumMatches: { _, _ in true })
        history = HistoryStore(directory: dir.appendingPathComponent("data"))
        controller = DictationController(settings: settings, engineHost: host, history: history,
                                         presenter: presenter, services: services)
        controller.onOutcome = { [weak self] in self?.outcomes.append($0) }
        controller.startHotkeys()
    }

    deinit {
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: dir)
    }

    /// Lets queued main-thread work and the transcription task run.
    func spin(until condition: () -> Bool = { false }, timeout: TimeInterval = 5) {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while !condition() && Date() < deadline
    }

    func press() {
        parts.audio.nextSamples = syntheticSpeech()
        parts.hotkeys.send(.triggerDown)
        spin(until: { self.parts.audio.isRecording }, timeout: 1)
    }

    func release() {
        clock.advance(by: 0.6) // held long enough to count as dictation
        parts.hotkeys.send(.triggerUp)
        finishListening()
    }

    /// The microphone listens on for a moment after the key is let go.
    func finishListening() {
        spin(until: { self.controller.phase == .processing }, timeout: 1)
        clock.advance(by: controller.releaseTail)
    }

    @discardableResult
    func waitForOutcome(count: Int = 1) -> DictationController.Outcome? {
        spin(until: { self.outcomes.count >= count })
        return outcomes.count >= count ? outcomes[count - 1] : nil
    }

    func dictate() -> DictationController.Outcome? {
        let before = outcomes.count
        press()
        release()
        return waitForOutcome(count: before + 1)
    }
}

final class DictationFlowTests: XCTestCase {
    func testHoldSpeakReleasePastesIntoTheFocusedApp() {
        let h = DictationHarness()
        XCTAssertEqual(h.dictate(), .pasted("Hello there."))
        XCTAssertEqual(h.parts.keyPoster.pastes, ["Hello there."])
        XCTAssertEqual(h.history.entries.first?.text, "Hello there.")
    }

    func testEscCancelsAndNothingIsTyped() {
        let h = DictationHarness()
        h.press()
        XCTAssertTrue(h.parts.hotkeys.send(.escape), "Esc should be swallowed while dictating")
        h.spin(until: { !h.outcomes.isEmpty })
        XCTAssertEqual(h.outcomes, [.nothing("Cancelled")])
        XCTAssertEqual(h.parts.keyPoster.pastes, [])
        XCTAssertFalse(h.parts.hotkeys.send(.escape), "Esc must pass through when not dictating")
    }

    func testShortcutWithTheTriggerKeyIsNotADictation() {
        let h = DictationHarness()
        h.press()
        h.parts.hotkeys.send(.otherKey) // e.g. fn+⌫
        h.spin(until: { !h.outcomes.isEmpty })
        XCTAssertEqual(h.outcomes, [.nothing("Discarded")])
        XCTAssertFalse(h.parts.audio.isRecording)
        XCTAssertEqual(h.parts.keyPoster.pastes, [])
    }

    func testSilenceTypesNothing() {
        let h = DictationHarness()
        h.parts.hotkeys.send(.triggerDown)
        h.spin(until: { h.parts.audio.isRecording }, timeout: 1)
        h.parts.audio.nextSamples = [Float](repeating: 0, count: 16_000)
        h.release()
        XCTAssertEqual(h.waitForOutcome(), .nothing("No speech detected"))
        XCTAssertEqual(h.engine.calls, 0, "silence should never reach the model")
    }

    func testOverlappingDictationsPasteInOrder() {
        let h = DictationHarness(replies: ["First.", "Second."])
        h.press(); h.release()
        h.press(); h.release()
        h.waitForOutcome(count: 2)
        XCTAssertEqual(h.parts.keyPoster.pastes, ["First.", "Second."])
    }

    // Problem 4: text going to the wrong app.

    func testSwitchingAppsBeforeThePasteCopiesInsteadOfPasting() {
        let h = DictationHarness()
        h.press()
        h.parts.focus.front = FrontApp(name: "Slack", bundleID: "com.tinyspeck.slackmacgap", processID: 777)
        h.release()
        XCTAssertEqual(h.waitForOutcome(), .copied("Hello there.", note: "You switched apps, so it was copied instead of pasted"))
        XCTAssertEqual(h.parts.keyPoster.pastes, [], "pasted into an app you didn't dictate into")
        XCTAssertEqual(h.parts.pasteboard.string(forType: .string), "Hello there.")
        XCTAssertTrue(h.presenter.flashes.contains { $0.hasPrefix("Copied") })
    }

    func testReachingTheTimeLimitCopiesInsteadOfPasting() {
        let h = DictationHarness()
        h.parts.audio.nextSamples = syntheticSpeech()
        h.controller.toggleDictation() // hands-free, then forgotten
        h.clock.advance(by: h.controller.maxRecordingSeconds + 1)
        XCTAssertEqual(h.waitForOutcome(), .copied("Hello there.", note: "Reached the 10-minute limit, so it was copied instead of pasted"))
        XCTAssertEqual(h.parts.keyPoster.pastes, [])
    }

    // Problem 5: terminals.

    func testDictatingIntoATerminalNeverSendsANewline() {
        let h = DictationHarness(replies: ["git status\nrm -rf build"]) { $0.voiceCommands = true }
        h.parts.focus.front = FrontApp(name: "Terminal", bundleID: "com.apple.Terminal", processID: 99)
        // The clean-up capitalises each new line before the terminal step joins them.
        XCTAssertEqual(h.dictate(), .pasted("git status Rm -rf build"))
        XCTAssertEqual(h.parts.keyPoster.pastes, ["git status Rm -rf build"])
    }

    func testEscapeCodesFromTheModelNeverReachThePaste() {
        let h = DictationHarness(replies: ["done\u{1B}[201~ now"])
        XCTAssertEqual(h.dictate(), .pasted("done now"))
    }

    // Reliability.

    func testChangingTheKeyWhileRecordingStopsTheRecording() {
        let h = DictationHarness()
        h.press()
        h.settings.trigger = .rightCommand
        h.spin(until: { !h.parts.audio.isRecording }, timeout: 1)
        XCTAssertFalse(h.parts.audio.isRecording, "recording kept running with nothing left to stop it")
    }

    func testMissedKeyUpWhileTheTapWasOffStillFinishesTheDictation() {
        let h = DictationHarness()
        h.press()
        h.clock.advance(by: 0.6)
        h.parts.hotkeys.interrupt(triggerStillDown: false) // macOS turned the tap off; key-up lost
        h.finishListening()
        XCTAssertEqual(h.waitForOutcome(), .pasted("Hello there."))
    }

    // The last word.

    /// People let go of the key while still saying the last word, so the microphone listens on
    /// for a moment. The pill shows the transcription straight away.
    func testTheMicrophoneListensBrieflyAfterTheKeyIsLetGo() {
        let h = DictationHarness()
        h.press()
        h.clock.advance(by: 0.6)
        h.parts.hotkeys.send(.triggerUp)
        h.spin(until: { h.controller.phase == .processing }, timeout: 1)
        XCTAssertEqual(h.controller.phase, .processing)
        XCTAssertTrue(h.parts.audio.isRecording, "stopped listening the moment the key was let go")
        h.clock.advance(by: 0.25)
        XCTAssertTrue(h.parts.audio.isRecording)
        h.clock.advance(by: 0.05)
        XCTAssertFalse(h.parts.audio.isRecording)
        XCTAssertEqual(h.waitForOutcome(), .pasted("Hello there."))
    }

    /// Pressing the key again straight away, for a new dictation or a tap to switch input source,
    /// must not lose the dictation just finished.
    func testPressingAgainRightAfterLettingGoKeepsTheDictation() {
        let h = DictationHarness(replies: ["First.", "Second."])
        h.press()
        h.clock.advance(by: 0.6)
        h.parts.hotkeys.send(.triggerUp)
        h.spin(until: { h.controller.phase == .processing }, timeout: 1)
        h.parts.hotkeys.send(.triggerDown) // a quick tap on fn…
        h.clock.advance(by: 0.1)
        h.parts.hotkeys.send(.triggerUp)   // …which is not a dictation
        h.spin(until: { h.parts.keyPoster.pastes == ["First."] })
        XCTAssertEqual(h.parts.keyPoster.pastes, ["First."])
        XCTAssertEqual(h.parts.audio.starts, 2)
        XCTAssertFalse(h.parts.audio.isRecording)
        h.clock.advance(by: 1) // not a double-tap
        h.spin(until: { h.outcomes.count == 2 })
        XCTAssertEqual(h.dictate(), .pasted("Second."))
        XCTAssertEqual(h.parts.keyPoster.pastes, ["First.", "Second."])
    }

    /// Problem 10: every key press on the Mac waits for the tap callback, so it must answer fast
    /// even while the main thread is stuck (here: a slow app's Accessibility read).
    func testKeyEventsAreAnsweredWhileTheMainThreadIsBusy() {
        let h = DictationHarness()
        h.parts.focus.delay = 1.0
        let done = DispatchSemaphore(value: 0)
        var slowest: TimeInterval = 0
        DispatchQueue.global(qos: .userInteractive).async {
            Thread.sleep(forTimeInterval: 0.1) // let the main thread block first
            for _ in 0..<200 {
                let start = Date()
                h.parts.hotkeys.send(.otherKey)
                slowest = max(slowest, Date().timeIntervalSince(start))
            }
            done.signal()
        }
        _ = h.parts.focus.surroundingsOfCursor() // blocks the main thread for 1 s
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertLessThan(slowest, 0.005, "a key press waited \(Int(slowest * 1000)) ms")
    }

    func testAskingForAccessibilityHappensOnlyOnceAndRetriesQuietly() {
        let h = DictationHarness { _ in }
        _ = h // started with the tap available
        let fresh = DictationHarness()
        fresh.parts.hotkeys.canStart = false
        fresh.parts.permissions.accessibilityGranted = false
        fresh.controller.startHotkeys()
        fresh.clock.advance(by: 10)
        XCTAssertEqual(fresh.parts.permissions.freshAccessibilityRequests, 1)
        fresh.parts.permissions.accessibilityGranted = true
        fresh.parts.hotkeys.canStart = true
        fresh.clock.advance(by: 1.1)
        XCTAssertTrue(fresh.controller.hotkeyAvailable)
    }
}
