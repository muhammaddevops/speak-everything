import Combine
import Foundation
import SpeakCore

/// User preferences, persisted in UserDefaults.
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    @Published var trigger: TriggerKey { didSet { defaults.set(trigger.rawValue, forKey: "trigger") } }
    @Published var activationMode: ActivationMode { didSet { defaults.set(activationMode.rawValue, forKey: "activationMode") } }
    @Published var modelID: String { didSet { defaults.set(modelID, forKey: "modelID") } }
    @Published var language: String { didSet { defaults.set(language, forKey: "language") } }
    @Published var inputDeviceUID: String { didSet { defaults.set(inputDeviceUID, forKey: "inputDeviceUID") } }
    @Published var playSounds: Bool { didSet { defaults.set(playSounds, forKey: "playSounds") } }
    @Published var removeFillers: Bool { didSet { defaults.set(removeFillers, forKey: "removeFillers") } }
    @Published var voiceCommands: Bool { didSet { defaults.set(voiceCommands, forKey: "voiceCommands") } }
    @Published var smartSpacing: Bool { didSet { defaults.set(smartSpacing, forKey: "smartSpacing") } }
    @Published var restoreClipboard: Bool { didSet { defaults.set(restoreClipboard, forKey: "restoreClipboard") } }
    @Published var vocabularyText: String { didSet { defaults.set(vocabularyText, forKey: "vocabularyText") } }
    @Published var replacementsText: String { didSet { defaults.set(replacementsText, forKey: "replacementsText") } }
    @Published var polishEnabled: Bool { didSet { defaults.set(polishEnabled, forKey: "polishEnabled") } }
    @Published var polishProvider: PolishProvider { didSet { defaults.set(polishProvider.rawValue, forKey: "polishProvider") } }
    @Published var polishBaseURL: String { didSet { defaults.set(polishBaseURL, forKey: "polishBaseURL") } }
    @Published var polishModel: String { didSet { defaults.set(polishModel, forKey: "polishModel") } }
    /// The user agreed to send dictations to the AI server at `polishBaseURL` although it isn't this Mac.
    @Published var polishAllowRemote: Bool { didSet { defaults.set(polishAllowRemote, forKey: "polishAllowRemote") } }
    @Published var keepHistory: Bool { didSet { defaults.set(keepHistory, forKey: "keepHistory") } }
    @Published var onboardingCompleted: Bool { didSet { defaults.set(onboardingCompleted, forKey: "onboardingCompleted") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        trigger = TriggerKey(rawValue: defaults.string(forKey: "trigger") ?? "") ?? .fn
        activationMode = ActivationMode(rawValue: defaults.string(forKey: "activationMode") ?? "") ?? .holdOrDoubleTap
        modelID = defaults.string(forKey: "modelID") ?? ModelCatalog.defaultModel.id
        language = defaults.string(forKey: "language") ?? "auto"
        inputDeviceUID = defaults.string(forKey: "inputDeviceUID") ?? ""
        playSounds = bool("playSounds", true)
        removeFillers = bool("removeFillers", true)
        voiceCommands = bool("voiceCommands", false)
        smartSpacing = bool("smartSpacing", true)
        restoreClipboard = bool("restoreClipboard", true)
        vocabularyText = defaults.string(forKey: "vocabularyText") ?? ""
        replacementsText = defaults.string(forKey: "replacementsText") ?? ""
        polishEnabled = bool("polishEnabled", false)
        polishProvider = PolishProvider(rawValue: defaults.string(forKey: "polishProvider") ?? "") ?? .ollama
        polishBaseURL = defaults.string(forKey: "polishBaseURL") ?? PolishProvider.ollama.defaultBaseURL
        polishModel = defaults.string(forKey: "polishModel") ?? ""
        polishAllowRemote = bool("polishAllowRemote", false)
        keepHistory = bool("keepHistory", true)
        onboardingCompleted = bool("onboardingCompleted", false)
    }

    /// Everything stored in the settings domain (tests check no dictated text ends up there).
    func defaultsSnapshot() -> [String: Any] {
        defaults.dictionaryRepresentation()
    }

    var selectedModel: ModelInfo {
        ModelCatalog.model(id: modelID) ?? ModelCatalog.defaultModel
    }

    var vocabulary: [String] { TextPostProcessor.parseVocabulary(vocabularyText) }

    var transcriptionOptions: TranscriptionOptions {
        TranscriptionOptions(language: language == "auto" ? nil : language, vocabulary: vocabulary)
    }

    var postProcessingOptions: PostProcessingOptions {
        PostProcessingOptions(removeFillers: removeFillers,
                              voiceCommands: voiceCommands,
                              vocabulary: vocabulary,
                              replacements: Replacement.parseList(replacementsText))
    }

    var polishConfig: PolishConfig {
        PolishConfig(provider: polishProvider, baseURL: polishBaseURL, model: polishModel, allowRemote: polishAllowRemote)
    }

    var polishReady: Bool { polishEnabled && !polishModel.isEmpty }
}
