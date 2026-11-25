import AppKit
import Combine
import SpeakCore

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

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hotkeyAvailable = false
    @Published private(set) var lastTranscript: String?

    /// Asks the app to show the relevant setup screen.
    var onNeedsAttention: ((Attention) -> Void)?

    let settings: AppSettings
    let engineHost: EngineHost
    let history: HistoryStore
    let overlay: OverlayController

    private let recorder = AudioRecorder()
    private let monitor: HotkeyMonitor
    private var machine: HotkeyStateMachine
    private let polisher = LLMPolisher()
    private var cancellables = Set<AnyCancellable>()

    private var recordingStartedAt = Date()
    private var recordingContext = PolishContext(appName: nil, bundleID: nil)
    private var handsFree = false
    private var feedbackShown = false
    private var feedbackWork: DispatchWorkItem?
    private var maxDurationWork: DispatchWorkItem?
    private var tapRetryTimer: Timer?
    private var requestedListenAccess = false
    private var activeJobs = 0

    private let maxRecordingSeconds: TimeInterval = 10 * 60
    /// Delay before showing the pill for a held key, so shortcuts like fn+⌫ stay invisible.
    private let holdFeedbackDelay: TimeInterval = 0.12

    init(settings: AppSettings, engineHost: EngineHost, history: HistoryStore, overlay: OverlayController) {
        self.settings = settings
        self.engineHost = engineHost
        self.history = history
        self.overlay = overlay
        self.monitor = HotkeyMonitor(trigger: settings.trigger)
        self.machine = HotkeyStateMachine(mode: settings.activationMode)

        monitor.handler = { [weak self] input in self?.handleHotkey(input) ?? false }
        recorder.onLevel = { [weak self] level in self?.overlay.model.push(level) }

        settings.$trigger.dropFirst().sink { [weak self] trigger in
            self?.monitor.trigger = trigger
            self?.machine.reset()
        }.store(in: &cancellables)
        settings.$activationMode.dropFirst().sink { [weak self] mode in
            self?.machine.mode = mode
            self?.machine.reset()
        }.store(in: &cancellables)
    }

    var isRecording: Bool { recorder.isRecording }

    // MARK: - Hotkey

    func startHotkeys() {
        if monitor.start() {
            hotkeyAvailable = true
            tapRetryTimer?.invalidate()
            tapRetryTimer = nil
            return
        }
        hotkeyAvailable = false
        guard tapRetryTimer == nil else { return }
        Log.info("Keyboard monitoring unavailable until Accessibility permission is granted")
        if !Permissions.accessibilityGranted {
            // Puts a working entry for this build in the Accessibility list and shows macOS's
            // prompt, so there is always something to switch on.
            Permissions.registerFreshAccessibilityEntry()
            Log.info("Asked macOS for Accessibility permission")
        }
        // Pick the permission up as soon as it's granted, no relaunch needed.
        tapRetryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self, Permissions.accessibilityGranted else { return }
            if self.monitor.start() {
                Log.info("Accessibility permission granted")
                self.hotkeyAvailable = true
                self.tapRetryTimer?.invalidate()
                self.tapRetryTimer = nil
            } else if !self.requestedListenAccess {
                Log.error("Accessibility is granted but the keyboard event tap could not be created; asking for Input Monitoring")
                self.requestedListenAccess = true
                _ = CGRequestListenEventAccess()
            }
        }
    }

    private func handleHotkey(_ input: HotkeyInput) -> Bool {
        let (action, swallow) = machine.handle(input, at: ProcessInfo.processInfo.systemUptime)
        if action != .none {
            // Leave the event-tap callback immediately; the work happens on the next run-loop turn.
            DispatchQueue.main.async { [weak self] in self?.perform(action) }
        }
        return swallow
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case .start(let handsFree): startRecording(handsFree: handsFree)
        case .stop: stopAndTranscribe()
        case .cancel: cancelRecording(userInitiated: true)
        case .discard: cancelRecording(userInitiated: false)
        case .none: break
        }
    }

    // MARK: - Menu actions

    func toggleDictation() {
        if recorder.isRecording {
            machine.reset()
            stopAndTranscribe()
        } else {
            machine.beginHandsFree()
            startRecording(handsFree: true)
        }
    }

    func pasteLastTranscript() {
        guard let text = lastTranscript ?? history.entries.first?.text else { return }
        // Let the menu close and focus return to the previous app first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            TextInserter.insert(text, restoreClipboard: self?.settings.restoreClipboard ?? true)
        }
    }

    // MARK: - Recording

    private func startRecording(handsFree: Bool) {
        if recorder.isRecording {
            self.handsFree = handsFree
            refreshPhase()
            return
        }
        guard Permissions.microphoneGranted else {
            machine.reset()
            if Permissions.microphoneStatus == .notDetermined {
                Permissions.requestMicrophone { _ in }
            } else {
                onNeedsAttention?(.microphone)
            }
            overlay.flash("Allow microphone access to dictate", symbol: "mic.slash")
            return
        }
        let model = settings.selectedModel
        guard ModelCatalog.isInstalled(model) else {
            machine.reset()
            overlay.flash("Download a speech model first", symbol: "arrow.down.circle")
            onNeedsAttention?(.model)
            return
        }
        engineHost.ensureLoaded(model)
        // Runs on the engine queue, so it overlaps with speaking and never delays the microphone.
        engineHost.prewarmIfIdle()

        let front = NSWorkspace.shared.frontmostApplication
        recordingContext = PolishContext(appName: front?.localizedName, bundleID: front?.bundleIdentifier)

        do {
            let micStart = Date()
            try recorder.start(deviceUID: settings.inputDeviceUID)
            Log.info("Microphone started in \(Int(Date().timeIntervalSince(micStart) * 1000)) ms")
        } catch {
            machine.reset()
            Log.error("Microphone failed to start: \(error.localizedDescription)")
            overlay.flash("Microphone unavailable", symbol: "mic.slash")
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
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.recorder.isRecording else { return }
            self.feedbackShown = true
            self.overlay.show(.listening(handsFree: self.handsFree))
            if self.settings.playSounds { Sounds.start() }
        }
        feedbackWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (handsFree ? 0 : holdFeedbackDelay), execute: work)

        maxDurationWork?.cancel()
        let limit = DispatchWorkItem { [weak self] in
            guard let self, self.recorder.isRecording else { return }
            Log.info("Maximum recording length reached")
            self.machine.reset()
            self.stopAndTranscribe()
        }
        maxDurationWork = limit
        DispatchQueue.main.asyncAfter(deadline: .now() + maxRecordingSeconds, execute: limit)
    }

    private func cancelRecording(userInitiated: Bool) {
        guard recorder.isRecording else { return }
        feedbackWork?.cancel()
        maxDurationWork?.cancel()
        recorder.stop()
        if userInitiated {
            if settings.playSounds { Sounds.cancel() }
            if activeJobs == 0 {
                phase = .idle
                overlay.flash("Cancelled", symbol: "xmark.circle", duration: 0.9)
                return
            }
        }
        refreshPhase()
    }

    private func stopAndTranscribe() {
        guard recorder.isRecording else { return }
        feedbackWork?.cancel()
        maxDurationWork?.cancel()
        let samples = recorder.stop()
        let audioSeconds = Double(samples.count) / AudioProcessing.sampleRate
        if settings.playSounds { Sounds.stop() }

        activeJobs += 1
        refreshPhase()

        let options = settings.transcriptionOptions
        let postOptions = settings.postProcessingOptions
        let polishConfig = settings.polishReady ? settings.polishConfig : nil
        let context = recordingContext
        let modelName = settings.selectedModel.displayName
        let engineHost = engineHost
        let polisher = polisher

        Task.detached(priority: .userInitiated) { [self] in
            let started = Date()
            func elapsed(_ since: Date) -> Int { Int(Date().timeIntervalSince(since) * 1000) }

            let analysis = AudioProcessing.analyzeSpeech(samples)
            guard analysis.hasSpeech else {
                Log.info("No speech in \(String(format: "%.1f", audioSeconds)) s recording")
                await MainActor.run { self.finishJob(text: nil, note: "No speech detected", record: nil) }
                return
            }
            let audio = AudioProcessing.normalized(Array(samples[analysis.speechRange]))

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
                        Log.error("AI polish skipped: \(error.localizedDescription)")
                    }
                    polishMs = elapsed(polishStarted)
                }
                let totalMs = elapsed(started)
                let finalText = text
                Log.info("Dictation \(String(format: "%.1f", audioSeconds)) s → \(text.count) chars | speech \(sttMs) ms | polish \(polishMs) ms | total \(totalMs) ms")
                let record = HistoryEntry(date: Date(), text: finalText, appName: context.appName,
                                          audioSeconds: audioSeconds, processingMs: totalMs,
                                          model: modelName, polished: polished)
                await MainActor.run { self.finishJob(text: finalText, note: "No speech detected", record: record) }
            } catch {
                Log.error("Transcription failed: \(error.localizedDescription)")
                await MainActor.run { self.finishJob(text: nil, note: "Transcription failed", record: nil) }
            }
        }
    }

    private func finishJob(text: String?, note: String, record: HistoryEntry?) {
        activeJobs = max(0, activeJobs - 1)
        guard let text, !text.isEmpty else {
            refreshPhase(note: note)
            return
        }
        var output = text
        if settings.smartSpacing, let around = FocusContext.surroundingsOfCursor() {
            output = TextPostProcessor.adjustForInsertion(output, before: around.before, after: around.after)
        }
        TextInserter.insert(output, restoreClipboard: settings.restoreClipboard)
        lastTranscript = text
        if settings.keepHistory, let record { history.add(record) }
        refreshPhase()
    }

    /// Derives the published phase and the overlay from what is actually happening.
    private func refreshPhase(note: String? = nil) {
        if recorder.isRecording {
            phase = .listening(handsFree: handsFree)
            if feedbackShown || handsFree {
                feedbackShown = true
                overlay.show(.listening(handsFree: handsFree))
            }
        } else if activeJobs > 0 {
            phase = .processing
            overlay.show(.processing)
        } else {
            phase = .idle
            if let note {
                overlay.flash(note, symbol: "waveform.slash", duration: 1.2)
            } else {
                overlay.hide()
            }
        }
    }
}
