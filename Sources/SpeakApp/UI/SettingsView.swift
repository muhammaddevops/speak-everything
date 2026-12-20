import AppKit
import SpeakCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var navigation: SettingsNavigation

    var body: some View {
        TabView(selection: $navigation.tab) {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            ModelsSettingsView()
                .tabItem { Label("Models", systemImage: "cpu") }
                .tag(SettingsTab.models)
            WritingSettingsView()
                .tabItem { Label("Writing", systemImage: "text.badge.checkmark") }
                .tag(SettingsTab.writing)
            DictionarySettingsView()
                .tabItem { Label("Dictionary", systemImage: "character.book.closed") }
                .tag(SettingsTab.dictionary)
            HistorySettingsView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(SettingsTab.history)
            AboutSettingsView()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 660, height: 560)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var controller: DictationController
    @State private var devices: [AudioInputDevice] = []
    @State private var launchAtLogin = false
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Dictation key") {
                Picker("Key", selection: $settings.trigger) {
                    ForEach(TriggerKey.allCases) { Text($0.label).tag($0) }
                }
                Picker("Mode", selection: $settings.activationMode) {
                    ForEach(ActivationMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if settings.trigger == .fn { GlobeKeyNotice() }
                Text("Press Esc at any time to cancel a dictation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Microphone") {
                Picker("Input", selection: $settings.inputDeviceUID) {
                    Text("System default").tag("")
                    ForEach(devices) { Text($0.name).tag($0.id) }
                }
                Toggle("Play start and stop sounds", isOn: $settings.playSounds)
                Text("Tip: AirPods switch to a low-quality call mode while their mic is on. Choosing the Mac's built-in microphone keeps your music sounding good and starts faster.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Behaviour") {
                Toggle("Restore my clipboard after inserting text", isOn: $settings.restoreClipboard)
                Toggle("Add spaces around dictated text automatically", isOn: $settings.smartSpacing)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                if let launchError {
                    Text(launchError).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Permissions") {
                PermissionsStatusView()
            }
        }
        .formStyle(.grouped)
        .onAppear {
            devices = controller.services.audio.inputDevices()
            launchAtLogin = controller.services.loginItem.isEnabled
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try controller.services.loginItem.setEnabled(enabled)
            launchError = nil
        } catch {
            launchError = "Couldn't change login item: \(error.localizedDescription). Move SpeakEverything to Applications and try again."
            launchAtLogin = controller.services.loginItem.isEnabled
        }
    }
}

struct GlobeKeyNotice: View {
    @EnvironmentObject var controller: DictationController
    @State private var ok = true
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            if !ok {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Set System Settings › Keyboard › “Press 🌐 key to” to **Do Nothing**, otherwise macOS opens the emoji picker or switches input source when you release fn.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Keyboard Settings") { SystemSettingsLinks.openKeyboardSettings() }
                    }
                }
            }
        }
        .onAppear { ok = controller.services.permissions.globeKeyDoesNothing }
        .onReceive(timer) { _ in ok = controller.services.permissions.globeKeyDoesNothing }
    }
}

struct PermissionsStatusView: View {
    @EnvironmentObject var controller: DictationController
    @State private var mic = false
    @State private var accessibility = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Group {
            PermissionRow(title: "Microphone", detail: "To hear you while the key is held.", granted: mic) {
                controller.services.permissions.requestMicrophone { mic = $0 }
            }
            PermissionRow(title: "Accessibility", detail: "To notice the dictation key and paste into the app you're using.",
                          granted: accessibility && controller.hotkeyAvailable) {
                controller.services.permissions.requestAccessibility()
            }
        }
        .onAppear(perform: refresh)
        .onReceive(timer) { _ in refresh() }
    }

    private func refresh() {
        mic = controller.services.permissions.microphoneGranted
        accessibility = controller.services.permissions.accessibilityGranted
    }
}

struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let action: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(granted ? .green : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Allow…", action: action)
            }
        }
    }
}

// MARK: - Models

struct ModelsSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var downloader: ModelDownloader
    @EnvironmentObject var engineHost: EngineHost

    private let languages: [String] = ["auto", "en", "ar", "ur", "hi", "bn", "fa", "tr", "es", "fr", "de", "it", "pt",
                                       "nl", "pl", "ru", "uk", "sv", "zh", "ja", "ko", "id", "ms", "vi", "th", "he", "el"]

    var body: some View {
        Form {
            Section {
                ForEach(ModelCatalog.all) { model in
                    ModelRow(model: model)
                }
            } header: {
                Text("Speech model")
            } footer: {
                SectionNote("Every model runs entirely on this Mac using the GPU. Nothing you say leaves your computer.")
            }

            Section("Language") {
                Picker("Spoken language", selection: $settings.language) {
                    ForEach(languages, id: \.self) { code in
                        Text(code == "auto" ? "Detect automatically" : (Locale.current.localizedString(forLanguageCode: code) ?? code)).tag(code)
                    }
                }
                .disabled(!settings.selectedModel.supportsLanguageSelection)
                if !settings.selectedModel.supportsLanguageSelection {
                    Text("Parakeet detects the language automatically (English and 24 European languages). For Arabic, Urdu, Hindi, Chinese and other languages, switch to Whisper Large v3 Turbo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Status") {
                LabeledContent("Engine", value: engineHost.state.description)
                LabeledContent("Model folder") {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: downloader.modelsDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(downloader.modelsDirectory)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ModelRow: View {
    let model: ModelInfo
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var downloader: ModelDownloader
    @State private var confirmDelete = false

    var body: some View {
        let _ = downloader.revision // re-evaluate installation state after downloads/deletes
        let installed = downloader.isInstalled(model)
        let selected = settings.modelID == model.id
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.displayName).font(.headline)
                    if model.id == ModelCatalog.defaultModel.id {
                        Text("Recommended")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    }
                }
                Text(model.summary).font(.callout).foregroundStyle(.secondary)
                Text("\(model.languages) · \(model.sizeDescription) · \(model.license)")
                    .font(.caption).foregroundStyle(.tertiary)
                if let progress = downloader.progress[model.id] {
                    ProgressView(value: progress)
                    Text("\(Int(progress * 100))%").font(.caption2).foregroundStyle(.secondary)
                }
                if let error = downloader.errors[model.id] {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if downloader.isDownloading(model) {
                    Button("Cancel") { downloader.cancel(model) }
                } else if installed {
                    if selected {
                        Text("In use").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button("Use") { settings.modelID = model.id }
                        Button("Delete", role: .destructive) { confirmDelete = true }
                            .buttonStyle(.link)
                            .font(.caption)
                    }
                } else {
                    Button("Download") {
                        downloader.download(model)
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if installed { settings.modelID = model.id } }
        .confirmationDialog("Delete \(model.displayName)?", isPresented: $confirmDelete) {
            Button("Delete \(model.sizeDescription)", role: .destructive) { downloader.delete(model) }
        } message: {
            Text("You can download it again later.")
        }
    }
}

// MARK: - Writing

struct WritingSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @State private var models: [String] = []
    @State private var status: String?
    @State private var testing = false
    @State private var testResult: String?

    private let polisher = LLMPolisher()
    private let sample = "um so I need to, uh, buy eggs milk and bread, no wait, not bread, bagels and I'll be home at 6"

    var body: some View {
        Form {
            Section("Clean-up (always instant)") {
                Toggle("Remove filler words (um, uh, erm, hmm)", isOn: $settings.removeFillers)
                Toggle("Voice commands: say “new line” or “new paragraph”", isOn: $settings.voiceCommands)
            }

            Section {
                Toggle("Polish dictation with a local AI model", isOn: $settings.polishEnabled)
                Picker("Server", selection: $settings.polishProvider) {
                    ForEach(PolishProvider.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .onChange(of: settings.polishProvider) { old, new in
                    if settings.polishBaseURL == old.defaultBaseURL || settings.polishBaseURL.isEmpty {
                        settings.polishBaseURL = new.defaultBaseURL
                    }
                    refreshModels()
                }
                TextField("Address", text: $settings.polishBaseURL)
                    .onSubmit { refreshModels() }
                    .onChange(of: settings.polishBaseURL) { _, _ in settings.polishAllowRemote = false }
                if !PolishText.isLocalAddress(settings.polishBaseURL) {
                    Toggle("Send dictations to another machine", isOn: $settings.polishAllowRemote)
                        .onChange(of: settings.polishAllowRemote) { _, _ in refreshModels() }
                    Text(settings.polishBaseURL.lowercased().hasPrefix("https://")
                         ? "This address isn't this Mac. With this on, everything you dictate is sent there."
                         : "This address isn't this Mac and isn't encrypted (http). With this on, everything you dictate is sent there in plain text.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                HStack {
                    Picker("Model", selection: $settings.polishModel) {
                        Text("Choose a model…").tag("")
                        ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
                    }
                    Button { refreshModels() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Reload the list of models")
                }
                if let status {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button(testing ? "Testing…" : "Test with a sample") { runTest() }
                        .disabled(testing || settings.polishModel.isEmpty)
                    Spacer()
                }
                if let testResult {
                    Text(testResult)
                        .font(.callout)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
                }
            } header: {
                Text("AI polish (optional)")
            } footer: {
                SectionNote("Rewrites each dictation so it reads like you typed it: fixes grammar, applies self-corrections (“at 3, no, 4”) and formats spoken lists, matching the style of the app you're in. It uses an open-source model on your Mac via Ollama (`brew install ollama`, then `ollama pull qwen3:4b`) or any OpenAI-compatible server such as llama.cpp. It adds roughly 0.3 to 1.5 seconds. If the server isn't reachable, the plain transcript is used.")
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshModels() }
    }

    private var modelChoices: [String] {
        var all = models
        if !settings.polishModel.isEmpty, !all.contains(settings.polishModel) { all.insert(settings.polishModel, at: 0) }
        return all
    }

    private func refreshModels() {
        let config = settings.polishConfig
        Task {
            do {
                let list = try await polisher.availableModels(config: config)
                await MainActor.run {
                    models = list
                    status = list.isEmpty ? "Connected, but no models are installed. Try `ollama pull qwen3:4b`." : "Connected · \(list.count) models available"
                    if settings.polishModel.isEmpty, let pick = Self.suggestedModel(list) { settings.polishModel = pick }
                }
            } catch {
                await MainActor.run {
                    models = []
                    status = "Couldn't reach \(config.baseURL). Is \(config.provider == .ollama ? "Ollama" : "the server") running?"
                }
            }
        }
    }

    /// Prefers small, fast instruction models.
    static func suggestedModel(_ list: [String]) -> String? {
        let preferences = ["qwen3:4b", "gemma3:4b", "llama3.2:3b", "qwen2.5:3b", "phi4-mini", "qwen3:8b", "llama3.1:8b", "gemma3"]
        for preference in preferences {
            if let match = list.first(where: { $0.lowercased().hasPrefix(preference) }) { return match }
        }
        return list.first
    }

    private func runTest() {
        testing = true
        testResult = nil
        let config = settings.polishConfig
        let input = TextPostProcessor.process(sample, options: settings.postProcessingOptions)
        Task {
            let started = Date()
            let output: String
            do {
                await polisher.preload(config: config)
                let warm = Date()
                let cleaned = try await polisher.polish(input, context: PolishContext(appName: "Notes", bundleID: "com.apple.Notes"), config: config)
                output = "“\(sample)”\n→ \(cleaned)\n\n\(Int(Date().timeIntervalSince(warm) * 1000)) ms (first load \(Int(warm.timeIntervalSince(started) * 1000)) ms)"
            } catch {
                output = "Test failed: \(error.localizedDescription)"
            }
            await MainActor.run {
                testResult = output
                testing = false
            }
        }
    }
}

// MARK: - Dictionary

struct DictionarySettingsView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                TextEditor(text: $settings.vocabularyText)
                    .font(.body.monospaced())
                    .frame(minHeight: 110)
            } header: {
                Text("Custom words")
            } footer: {
                SectionNote("Names, brands and jargon, separated by commas or new lines (e.g. Kubernetes, Siobhan, SpeakEverything). Whisper models are nudged to recognise them, and every model fixes their capitalisation.")
            }

            Section {
                TextEditor(text: $settings.replacementsText)
                    .font(.body.monospaced())
                    .frame(minHeight: 110)
            } header: {
                Text("Replacements")
            } footer: {
                SectionNote("One per line: what you say -> what gets typed. For example `my email -> me@example.com` or `smiley face -> 🙂`. Use \\n for a line break.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - History

struct HistorySettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var controller: DictationController
    @State private var confirmClear = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Toggle("Keep a history of dictations on this Mac", isOn: $settings.keepHistory)
                Spacer()
                Button("Clear All", role: .destructive) { confirmClear = true }
                    .disabled(history.entries.isEmpty)
            }
            .padding(16)
            Divider()
            if history.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform").font(.largeTitle).foregroundStyle(.tertiary)
                    Text("Your dictations will appear here.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(history.entries) { entry in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.text).textSelection(.enabled)
                            Text(meta(for: entry)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            controller.copyToClipboard(entry.text)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy")
                    }
                    .padding(.vertical, 3)
                    .contextMenu {
                        Button("Copy") { controller.copyToClipboard(entry.text) }
                        Button("Delete", role: .destructive) { history.remove(entry) }
                    }
                }
            }
        }
        .confirmationDialog("Delete all \(history.entries.count) dictations from history?", isPresented: $confirmClear) {
            Button("Delete All", role: .destructive) { history.clear() }
        }
    }

    private func meta(for entry: HistoryEntry) -> String {
        var parts = [Self.dateFormatter.string(from: entry.date)]
        if let app = entry.appName { parts.append(app) }
        parts.append(String(format: "%.1f s audio", entry.audioSeconds))
        parts.append("\(entry.processingMs) ms")
        parts.append(entry.model + (entry.polished ? " + AI polish" : ""))
        return parts.joined(separator: " · ")
    }
}

// MARK: - About

struct AboutSettingsView: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SpeakEverything").font(.title2.bold())
                        Text("Version \(version) · Free and open source (MIT)").foregroundStyle(.secondary)
                        Text("Private, on-device dictation for every app.").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
                Link("github.com/muhammaddevops/speak-everything",
                     destination: URL(string: "https://github.com/muhammaddevops/speak-everything")!)
            }

            Section("Built with open source") {
                LabeledContent("whisper.cpp / ggml", value: "MIT")
                LabeledContent("NVIDIA Parakeet TDT 0.6B v3", value: "CC-BY-4.0")
                LabeledContent("OpenAI Whisper models", value: "MIT")
                LabeledContent("Ollama (optional)", value: "MIT")
            }

            Section("Troubleshooting") {
                LabeledContent("Log file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(Log.fileURL.map { [$0] } ?? []) }
                }
                Text("The log records timings and errors only, never what you said.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// The note under a settings section: small, grey and aligned left. Newer versions of macOS set a
/// grouped form's footer at full size and aligned right, as if it held buttons.
private struct SectionNote: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
