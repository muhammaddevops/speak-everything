import SpeakCore
import SwiftUI

/// First-run setup: permissions, model download, key choice and a place to try it.
struct OnboardingView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var downloader: ModelDownloader
    @EnvironmentObject var engineHost: EngineHost
    @EnvironmentObject var controller: DictationController
    var onDone: () -> Void

    @State private var mic = false
    @State private var accessibility = false
    @State private var tryText = ""
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var model: ModelInfo { settings.selectedModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to SpeakEverything").font(.title2.bold())
                    Text("Hold a key, speak, and your words appear wherever you're typing. Everything runs privately on this Mac.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                Step(number: 1, title: "Allow the microphone",
                     detail: "SpeakEverything only listens while you hold the dictation key.",
                     done: mic) {
                    Button("Allow") { controller.services.permissions.requestMicrophone { mic = $0 } }
                }

                Step(number: 2, title: "Allow Accessibility",
                     detail: "Lets SpeakEverything notice the dictation key and type into other apps. Switch on SpeakEverything in the list that opens.",
                     done: accessibility && controller.hotkeyAvailable) {
                    Button("Open Settings") { controller.services.permissions.requestAccessibility() }
                }

                Step(number: 3, title: "Download the speech model",
                     detail: "\(model.displayName) · \(model.sizeDescription) · \(model.languages)",
                     done: isInstalled) {
                    if let progress = downloader.progress[model.id] {
                        VStack(alignment: .trailing) {
                            ProgressView(value: progress).frame(width: 120)
                            Text("\(Int(progress * 100))%").font(.caption2).foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Download") { downloader.download(model) }
                    }
                }
                if let error = downloader.errors[model.id] {
                    Text(error).font(.caption).foregroundStyle(.red).padding(.leading, 38)
                }

                Step(number: 4, title: "Pick your dictation key",
                     detail: "Hold it to talk and let go to insert. Double-tap for hands-free, Esc to cancel.",
                     done: true) {
                    Picker("", selection: $settings.trigger) {
                        ForEach(TriggerKey.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }
                if settings.trigger == .fn {
                    GlobeKeyNotice().padding(.leading, 38)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Try it").font(.headline)
                Text(tryHint).font(.callout).foregroundStyle(.secondary)
                TextEditor(text: $tryText)
                    .font(.body)
                    .frame(height: 76)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            }

            HStack {
                Text("Speak Arabic, Urdu or Hindi? Choose Whisper Large v3 Turbo under Settings › Models.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") {
                    settings.onboardingCompleted = true
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
        .onAppear(perform: refreshPermissions)
        .onReceive(timer) { _ in refreshPermissions() }
    }

    private func refreshPermissions() {
        mic = controller.services.permissions.microphoneGranted
        accessibility = controller.services.permissions.accessibilityGranted
    }

    private var isInstalled: Bool {
        _ = downloader.revision
        return downloader.isInstalled(model)
    }

    private var tryHint: String {
        if !(mic && accessibility && controller.hotkeyAvailable) { return "Finish the steps above, then click in the box below and hold \(settings.trigger.shortLabel) while you speak." }
        if !isInstalled { return "Waiting for the speech model to download…" }
        if case .loading = engineHost.state { return "Loading the speech model…" }
        return "Click in the box, hold \(settings.trigger.shortLabel), say something, and let go."
    }
}

private struct Step<Accessory: View>: View {
    let number: Int
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(done ? Color.green : Color.secondary.opacity(0.2))
                    .frame(width: 26, height: 26)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 12, weight: .semibold))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !done || number == 4 { accessory() }
        }
    }
}
