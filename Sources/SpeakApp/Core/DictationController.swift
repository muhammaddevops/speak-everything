import AppKit
import Combine
import SpeakCore

/// What the dictation shows on screen: the overlay pill. Tests pass a recorder instead.
protocol FeedbackPresenter: AnyObject {
    func show(_ mode: OverlayModel.Mode)
    func flash(_ text: String, symbol: String, duration: TimeInterval)
    func hide()
    func pushLevel(_ level: Float)
}

/// Orchestrates one dictation: hotkey → microphone → speech model → clean-up → paste.
/// State is confined to the main thread; only the transcription itself runs elsewhere.
final class DictationController: ObservableObject, @unchecked Sendable {
    enum Phase: Equatable {
        case idle
        case listening(handsFree: Bool)
        case processing
    }

    enum Attention {
        case microphone
        case accessibility
        case model
    }

    /// How a dictation ended, for tests and the test host.
    enum Outcome: Equatable {
        case pasted(String)
        /// Put on the clipboard instead of pasted, with the reason.
        case copied(String, note: String)
        case nothing(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hotkeyAvailable = false
    @Published private(set) var lastTranscript: String?

    /// Asks the app to show the relevant setup screen.
    var onNeedsAttention: ((Attention) -> Void)?
    /// Called on the main thread after every dictation.
    var onOutcome: ((Outcome) -> Void)?

    let settings: AppSettings
    let engineHost: EngineHost
    let history: HistoryStore
    let services: SystemServices
    private let presenter: FeedbackPresenter

    private var recorder: AudioSource { services.audio }
    private var monitor: HotkeySource { services.hotkeys }
    private var permissions: PermissionsProvider { services.permissions }
    private var scheduler: Scheduler { services.scheduler }
    private let clipboard: ClipboardWriter
    /// Key events arrive on the keyboard tap's own thread, so the state machine is locked.
    private var machine: HotkeyStateMachine
    private let machineLock = NSLock()
    let polisher: LLMPolisher
    private var cancellables = Set<AnyCancellable>()

    private var recordingStartedAt = Date()
    private var recordingContext = PolishContext(appName: nil, bundleID: nil)
    /// The app in front when the dictation started: the only app it may be pasted into.
    private var recordingFront: FrontApp?
    private var handsFree = false
    private var feedbackShown = false
    private var feedbackWork: ScheduledWork?
    private var maxDurationWork: ScheduledWork?
    /// Set from letting go of the key until the microphone stops.
    private var releaseWork: ScheduledWork?
    private var tapRetryWork: ScheduledWork?
    private var requestedListenAccess = false
    private var activeJobs = 0

    let maxRecordingSeconds: TimeInterval = 10 * 60
    /// How long the microphone listens on after the key is let go: people often let go while
    /// still saying the last word.
    let releaseTail: TimeInterval = 0.3
    /// Delay before showing the pill for a held key, so shortcuts like fn+⌫ stay invisible.
    private let holdFeedbackDelay: TimeInterval = 0.12

    init(settings: AppSettings, engineHost: EngineHost, history: HistoryStore, presenter: FeedbackPresenter,
         services: SystemServices, polisher: LLMPolisher = LLMPolisher()) {
        self.settings = settings
        self.engineHost = engineHost
        self.history = history
        self.presenter = presenter
        self.services = services
        self.polisher = polisher
        self.clipboard = ClipboardWriter(pasteboard: services.pasteboard, keyPoster: services.keyPoster,
                                         scheduler: services.scheduler)
        self.machine = HotkeyStateMachine(mode: settings.activationMode)

        services.hotkeys.trigger = settings.trigger
        services.hotkeys.handler = { [weak self] input in self?.handleHotkey(input) ?? false }
        services.audio.onLevel = { [weak self] level in self?.presenter.pushLevel(level) }
        services.hotkeys.onInterrupted = { [weak self] triggerStillDown in
            // macOS switched the tap off for a moment. If the key was let go meanwhile, finish
            // the dictation as if the key-up had arrived, instead of recording on.
            guard let self, !triggerStillDown else { return }
            _ = self.handleHotkey(.triggerUp)
        }

        // Changing the key or mode mid-recording would leave nothing able to stop it.
        settings.$trigger.dropFirst().sink { [weak self] trigger in
            guard let self else { return }
            self.monitor.trigger = trigger
            self.withMachine { $0.reset() }
            if self.recorder.isRecording { self.cancelRecording(userInitiated: false) }
        }.store(in: &cancellables)
        settings.$activationMode.dropFirst().sink { [weak self] mode in
            guard let self else { return }
            self.withMachine { $0.mode = mode; $0.reset() }
            if self.recorder.isRecording { self.cancelRecording(userInitiated: false) }
        }.store(in: &cancellables)
    }

    var isRecording: Bool { recorder.isRecording }

    // MARK: - Hotkey

    func startHotkeys() {
        if monitor.start() {
            hotkeyAvailable = true
            tapRetryWork?.cancel()
            tapRetryWork = nil
            return
        }
        hotkeyAvailable = false
        guard tapRetryWork == nil else { return }
        Log.info("Keyboard monitoring unavailable until Accessibility permission is granted")
        if !permissions.accessibilityGranted {
            // Puts a working entry for this build in the Accessibility list and shows macOS's
            // prompt, so there is always something to switch on.
            permissions.registerFreshAccessibilityEntry()
            Log.info("Asked macOS for Accessibility permission")
        }
        // Pick the permission up as soon as it's granted, no relaunch needed.
        retryHotkeys()
    }

    private func retryHotkeys() {
        tapRetryWork = scheduler.after(1.0) { [weak self] in
            guard let self else { return }
            guard self.permissions.accessibilityGranted else { return self.retryHotkeys() }
            if self.monitor.start() {
                Log.info("Accessibility permission granted")
                self.hotkeyAvailable = true
                self.tapRetryWork = nil
                return
            }
            if !self.requestedListenAccess {
                Log.error("Accessibility is granted but the keyboard event tap could not be created; asking for Input Monitoring")
                self.requestedListenAccess = true
                self.permissions.requestListenEventAccess()
            }
            self.retryHotkeys()
        }
    }

    private func handleHotkey(_ input: HotkeyInput) -> Bool {
        // Runs on the keyboard tap's thread: decide quickly, never wait for the main thread.
        let now = scheduler.now
        let (action, swallow) = withMachine { $0.handle(input, at: now) }
        if action != .none {
            // Leave the event-tap callback immediately; the work happens on the next run-loop turn.
            DispatchQueue.main.async { [weak self] in self?.perform(action) }
        }
        return swallow
    }

    @discardableResult
    private func withMachine<T>(_ body: (inout HotkeyStateMachine) -> T) -> T {
        machineLock.lock()
        defer { machineLock.unlock() }
        return body(&machine)
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .start(let handsFree): startRecording(handsFree: handsFree)
        case .stop: stopAndTranscribe(listenOn: releaseTail)
        case .cancel: cancelRecording(userInitiated: true)
        case .discard: cancelRecording(userInitiated: false)
        case .none: break
        }
    }

    // MARK: - Menu actions

    func toggleDictation() {
        if recorder.isRecording {
            withMachine { $0.reset() }
            stopAndTranscribe()
        } else {
            withMachine { $0.beginHandsFree() }
            startRecording(handsFree: true)
        }
    }

    func pasteLastTranscript() {
        guard let text = lastTranscript ?? history.entries.first?.text else { return }
        // Let the menu close and focus return to the previous app first.
        scheduler.after(0.2) { [weak self] in
            guard let self else { return }
            let bundleID = self.services.focus.frontmostApp()?.bundleID
            self.clipboard.insert(TextSafety.prepareForPaste(text, bundleID: bundleID),
                                  restoreClipboard: self.settings.restoreClipboard, targetBundleID: bundleID)
        }
    }

    func copyToClipboard(_ text: String) {
        clipboard.copy(text)
    }

    // MARK: - Recording

    private func startRecording(handsFree: Bool) {
        // Pressed again while still listening after the last key-up: finish that one first.
        if releaseWork != nil { stopAndTranscribe() }
        if recorder.isRecording {
            self.handsFree = handsFree
            refreshPhase()
            return
        }
        guard permissions.microphoneGranted else {
            withMachine { $0.reset() }
            if permissions.microphoneStatus == .notDetermined {
                permissions.requestMicrophone { _ in }
            } else {
                onNeedsAttention?(.microphone)
            }
            presenter.flash("Allow microphone access to dictate", symbol: "mic.slash", duration: 1.6)
            return
        }
        let model = settings.selectedModel
        guard engineHost.isInstalled(model) else {
            withMachine { $0.reset() }
            presenter.flash("Download a speech model first", symbol: "arrow.down.circle", duration: 1.6)
            onNeedsAttention?(.model)
            return
        }
        engineHost.ensureLoaded(model)
        // Runs on the engine queue, so it overlaps with speaking and never delays the microphone.
        engineHost.prewarmIfIdle()

        let front = services.focus.frontmostApp()
        recordingFront = front
        recordingContext = PolishContext(appName: front?.name, bundleID: front?.bundleID)

        do {
            let micStart = Date()
            try recorder.start(deviceUID: settings.inputDeviceUID)
            Log.info("Microphone started in \(Int(Date().timeIntervalSince(micStart) * 1000)) ms")
        } catch {
            withMachine { $0.reset() }
            Log.error("Microphone failed to start: \(error.localizedDescription)")
            presenter.flash("Microphone unavailable", symbol: "mic.slash", duration: 1.6)
            return
        }
        recordingStartedAt = Date()
        self.handsFree = handsFree
        feedbackShown = false
        phase = .listening(handsFree: handsFree)

        if settings.polishReady {
            let config = settings.polishConfig
            Task { [polisher] in await polisher.preload(config: config) }
        }

        feedbackWork?.cancel()
        feedbackWork = scheduler.after(handsFree ? 0 : holdFeedbackDelay) { [weak self] in
            guard let self, self.recorder.isRecording else { return }
            self.feedbackShown = true
            self.presenter.show(.listening(handsFree: self.handsFree))
            if self.settings.playSounds { Sounds.start() }
        }

        maxDurationWork?.cancel()
        maxDurationWork = scheduler.after(maxRecordingSeconds) { [weak self] in
            guard let self, self.recorder.isRecording else { return }
            Log.info("Maximum recording length reached")
            self.withMachine { $0.reset() }
            self.stopAndTranscribe(reachedLimit: true)
        }
    }

    private func cancelRecording(userInitiated: Bool) {
        // The key was already let go, so this dictation is finished: never drop it.
        if releaseWork != nil {
            stopAndTranscribe()
            return
        }
        guard recorder.isRecording else { return }
        feedbackWork?.cancel()
        maxDurationWork?.cancel()
        recorder.stop()
        if userInitiated {
            if settings.playSounds { Sounds.cancel() }
            if activeJobs == 0 {
                phase = .idle
                presenter.flash("Cancelled", symbol: "xmark.circle", duration: 0.9)
                onOutcome?(.nothing("Cancelled"))
                return
            }
        }
        refreshPhase()
        onOutcome?(.nothing(userInitiated ? "Cancelled" : "Discarded"))
    }

    /// Stops listening, after `listenOn` seconds if given, and transcribes. Called again while
    /// still listening on, it stops at once.
    private func stopAndTranscribe(reachedLimit: Bool = false, listenOn: TimeInterval = 0) {
        guard recorder.isRecording else { return }
        if let pending = releaseWork {
            pending.cancel()
            releaseWork = nil
            transcribeRecording(reachedLimit: reachedLimit)
            return
        }
        feedbackWork?.cancel()
        maxDurationWork?.cancel()
        guard listenOn > 0 else {
            transcribeRecording(reachedLimit: reachedLimit)
            return
        }
        releaseWork = scheduler.after(listenOn) { [weak self] in
            guard let self, self.releaseWork != nil else { return }
            self.releaseWork = nil
            self.transcribeRecording(reachedLimit: false)
        }
        refreshPhase()
    }

    private func transcribeRecording(reachedLimit: Bool) {
        let samples = recorder.stop()
        let audioSeconds = Double(samples.count) / AudioProcessing.sampleRate
        // Only now, so the microphone never records the sound.
        if settings.playSounds { Sounds.stop() }

        activeJobs += 1
        refreshPhase()

        let options = settings.transcriptionOptions
        let postOptions = settings.postProcessingOptions
        let polishConfig = settings.polishReady ? settings.polishConfig : nil
        let context = recordingContext
        let front = recordingFront
        let modelName = settings.selectedModel.displayName
        let engineHost = engineHost
        let polisher = polisher

        Task.detached(priority: .userInitiated) { [self] in
            let started = Date()
            func elapsed(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }

            let analysis = AudioProcessing.analyzeSpeech(samples)
            guard analysis.hasSpeech else {
                Log.info("No speech in \(String(format: "%.1f", audioSeconds)) s recording | \(Self.levels(analysis))")
                await MainActor.run { self.finishJob(text: nil, note: "No speech detected", record: nil, front: front, reachedLimit: reachedLimit) }
                return
            }
            let audio = AudioProcessing.normalized(Array(samples[analysis.speechRange]), background: analysis.background)
            // Where the kept audio starts and ends in the recording: a word cut at either end shows here.
            let kept = String(format: "%.1f–%.1f s", Double(analysis.speechRange.lowerBound) / AudioProcessing.sampleRate,
                              Double(analysis.speechRange.upperBound) / AudioProcessing.sampleRate)

            do {
                let raw = try await engineHost.transcribe(audio, options: options)
                let sttMs = elapsed(started)
                var text = TextPostProcessor.process(raw, options: postOptions)
                var polished = false
                var polishMs = 0
                if let polishConfig, LLMPolisher.wordCount(text) >= 4 {
                    let polishStarted = Date()
                    do {
                        text = try await polisher.polish(text, context: context, config: polishConfig)
                        polished = true
                    } catch {
                        Log.error("AI polish skipped: \(LLMPolisher.logDescription(error))")
                    }
                    polishMs = elapsed(polishStarted)
                }
                let totalMs = elapsed(started)
                let finalText = text
                Log.info("Dictation \(String(format: "%.1f", audioSeconds)) s → \(text.count) chars | kept \(kept), \(Self.levels(analysis)) | speech \(sttMs) ms | polish \(polishMs) ms | total \(totalMs) ms")
                let record = HistoryEntry(date: Date(), text: finalText, appName: context.appName,
                                          audioSeconds: audioSeconds, processingMs: totalMs,
                                          model: modelName, polished: polished)
                await MainActor.run { self.finishJob(text: finalText, note: "No speech detected", record: record, front: front, reachedLimit: reachedLimit) }
            } catch {
                Log.error("Transcription failed: \(error.localizedDescription)")
                await MainActor.run { self.finishJob(text: nil, note: "Transcription failed", record: nil, front: front, reachedLimit: reachedLimit) }
            }
        }
    }

    /// The microphone levels of a recording, for the log: numbers only, never what was said.
    static func levels(_ analysis: AudioProcessing.SpeechAnalysis) -> String {
        String(format: "voice %.0f dBFS, background %.0f dBFS", analysis.voiceDB, analysis.backgroundDB)
    }

    private func finishJob(text: String?, note: String, record: HistoryEntry?, front: FrontApp?, reachedLimit: Bool) {
        activeJobs = max(0, activeJobs - 1)
        guard let text, !text.isEmpty else {
            refreshPhase(note: note)
            onOutcome?(.nothing(note))
            return
        }
        lastTranscript = text
        if settings.keepHistory, let record { history.add(record) }

        // Only ever paste into the app you were dictating into. If you switched apps while it
        // was transcribing, or a forgotten hands-free session hit the time limit, leave the text
        // on the clipboard (this Mac only) for you to paste yourself.
        let switchedApps = front != nil && services.focus.frontmostApp()?.processID != front?.processID
        if switchedApps || reachedLimit {
            clipboard.copy(text, localOnly: true)
            refreshPhase()
            let why = reachedLimit ? "Reached the 10-minute limit" : "You switched apps"
            presenter.flash(reachedLimit ? "Copied: reached the 10-minute limit" : "Copied, not pasted: you switched apps",
                            symbol: "doc.on.clipboard", duration: 2.5)
            Log.info("\(why); copied instead of pasted")
            onOutcome?(.copied(text, note: "\(why), so it was copied instead of pasted"))
            return
        }

        var output = text
        if settings.smartSpacing, let around = services.focus.surroundingsOfCursor() {
            output = TextPostProcessor.adjustForInsertion(output, before: around.before, after: around.after)
        }
        // No control characters anywhere, and no line breaks into a terminal (they'd run commands).
        output = TextSafety.prepareForPaste(output, bundleID: front?.bundleID)
        clipboard.insert(output, restoreClipboard: settings.restoreClipboard, targetBundleID: front?.bundleID)
        refreshPhase()
        onOutcome?(.pasted(output))
    }

    /// Derives the published phase and the overlay from what is actually happening.
    private func refreshPhase(note: String? = nil) {
        if recorder.isRecording, releaseWork == nil {
            phase = .listening(handsFree: handsFree)
            if feedbackShown || handsFree {
                feedbackShown = true
                presenter.show(.listening(handsFree: handsFree))
            }
        } else if activeJobs > 0 || releaseWork != nil {
            phase = .processing
            presenter.show(.processing)
        } else {
            phase = .idle
            if let note {
                presenter.flash(note, symbol: "waveform.slash", duration: 1.2)
            } else {
                presenter.hide()
            }
        }
    }
}
