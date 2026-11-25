import Foundation
import SpeakCore

// speak-cli: exercise the SpeakEverything pipeline from the terminal.
//
//   speak-cli models
//   speak-cli transcribe [--model <id>] [--language <code>] [--raw] [--polish <ollama-model>] <audio>...
//   speak-cli bench <audio>...
//   speak-cli eval <manifest.tsv> [--model <id>]    word error rate and speed per clip, as JSON
//   speak-cli load --model <id> --file <path>       load a model file and run it once (robustness tests)
//   --models-dir <dir> before the command reads models from <dir>

func usage() -> Never {
    print("""
    usage:
      speak-cli models
      speak-cli transcribe [--model <id>] [--language <code>] [--vocab "a,b"] [--raw] [--polish <ollama-model>] <audio>...
      speak-cli bench <audio>...
      speak-cli eval <manifest.tsv> [--model <id>]
      speak-cli load --model <id> --file <path>
      (any command) --models-dir <dir> before the command
    """)
    exit(2)
}

var modelsDirectory = ModelCatalog.modelsDirectory

/// Which clips a model can be judged on: English-only models get English, Parakeet gets English
/// and the European languages it supports, multilingual Whisper gets everything.
func supports(_ model: ModelInfo, _ language: String) -> Bool {
    if language == "none" || language == "en" { return true }
    if model.id.contains(".en") { return false }
    if model.engine == .parakeet {
        return ["bg", "hr", "cs", "da", "nl", "et", "fi", "fr", "de", "el", "hu", "it", "lv", "lt", "mt", "pl",
                "pt", "ro", "sk", "sl", "es", "sv", "ru", "uk"].contains(language)
    }
    return true
}

func load(_ model: ModelInfo, file: URL? = nil) -> TranscriptionEngine {
    let url = file ?? ModelCatalog.localURL(for: model, in: modelsDirectory)
    let start = Date()
    do {
        let engine = try EngineFactory.load(model, from: url)
        let loadMs = Int(Date().timeIntervalSince(start) * 1000)
        let warmStart = Date()
        EngineFactory.warmUp(engine)
        let warmMs = Int(Date().timeIntervalSince(warmStart) * 1000)
        FileHandle.standardError.write("[\(model.id)] load \(loadMs) ms, warm-up \(warmMs) ms\n".data(using: .utf8)!)
        return engine
    } catch {
        FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

func transcribe(_ engine: TranscriptionEngine, file: String, options: TranscriptionOptions) -> (String, Double, Int) {
    let samples: [Float]
    do {
        samples = try AudioProcessing.loadAudioFile(URL(fileURLWithPath: file))
    } catch {
        FileHandle.standardError.write("error reading \(file): \(error)\n".data(using: .utf8)!)
        exit(1)
    }
    let audioSeconds = Double(samples.count) / AudioProcessing.sampleRate
    let start = Date()
    let text = (try? engine.transcribe(samples, options: options)) ?? "<failed>"
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    return (text, audioSeconds, ms)
}

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--models-dir", args.count >= 2 {
    modelsDirectory = URL(fileURLWithPath: args[1], isDirectory: true)
    args.removeFirst(2)
}
guard let command = args.first else { usage() }
args.removeFirst()

switch command {
case "models":
    for model in ModelCatalog.all {
        let mark = ModelCatalog.isInstalled(model, in: modelsDirectory) ? "installed" : "not installed"
        print("\(model.id.padding(toLength: 30, withPad: " ", startingAt: 0)) \(model.sizeDescription.padding(toLength: 9, withPad: " ", startingAt: 0)) \(mark)  — \(model.languages)")
    }

case "transcribe":
    var modelID = ModelCatalog.defaultModel.id
    var language: String?
    var raw = false
    var polishModel: String?
    var vocab: [String] = []
    var files: [String] = []
    func value() -> String {
        if args.isEmpty { usage() }
        return args.removeFirst()
    }
    while !args.isEmpty {
        let a = args.removeFirst()
        switch a {
        case "--model": modelID = value()
        case "--language": language = value()
        case "--vocab": vocab = (value()).split(separator: ",").map(String.init)
        case "--raw": raw = true
        case "--polish": polishModel = value()
        default: files.append(a)
        }
    }
    guard let model = ModelCatalog.model(id: modelID), !files.isEmpty else { usage() }
    let engine = load(model)
    let options = TranscriptionOptions(language: language, vocabulary: vocab)
    for file in files {
        let (text, seconds, ms) = transcribe(engine, file: file, options: options)
        var output = raw ? text : TextPostProcessor.process(text, options: PostProcessingOptions())
        if let polishModel {
            let config = PolishConfig(provider: .ollama, baseURL: "http://localhost:11434", model: polishModel)
            let semaphore = DispatchSemaphore(value: 0)
            let polishStart = Date()
            let input = output
            Task {
                do {
                    output = try await LLMPolisher().polish(input, context: PolishContext(appName: "Notes", bundleID: "com.apple.Notes"), config: config)
                } catch {
                    FileHandle.standardError.write("polish failed: \(error.localizedDescription)\n".data(using: .utf8)!)
                }
                semaphore.signal()
            }
            semaphore.wait()
            FileHandle.standardError.write("polish \(Int(Date().timeIntervalSince(polishStart) * 1000)) ms\n".data(using: .utf8)!)
        }
        FileHandle.standardError.write(String(format: "%@: %.1fs audio in %d ms (%.0fx realtime)\n", file, seconds, ms, seconds * 1000 / Double(max(ms, 1))).data(using: .utf8)!)
        print(output)
    }

case "bench":
    guard !args.isEmpty else { usage() }
    for model in ModelCatalog.all where ModelCatalog.isInstalled(model, in: modelsDirectory) {
        let engine = load(model)
        for file in args {
            var timings: [Int] = []
            var text = ""
            for _ in 0..<3 {
                let result = transcribe(engine, file: file, options: TranscriptionOptions(language: "en"))
                text = result.0
                timings.append(result.2)
            }
            let best = timings.min() ?? 0
            print("\(model.id) | \((file as NSString).lastPathComponent) | best \(best) ms | \(text)")
        }
    }

case "eval":
    guard let manifestPath = args.first else { usage() }
    args.removeFirst()
    var modelID = ModelCatalog.defaultModel.id
    if args.first == "--model", args.count >= 2 { modelID = args[1] }
    guard let model = ModelCatalog.model(id: modelID) else { usage() }
    let manifestURL = URL(fileURLWithPath: manifestPath)
    let base = manifestURL.deletingLastPathComponent()
    guard let manifest = try? String(contentsOf: manifestURL, encoding: .utf8) else { usage() }
    let engine = load(model)
    var clips: [[String: Any]] = []
    var totalErrors = 0, totalWords = 0, totalMs = 0
    var totalAudio = 0.0
    for line in manifest.split(separator: "\n") where !line.hasPrefix("#") {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3 else { continue }
        let (file, language, reference) = (fields[0], fields[1], fields[2])
        guard supports(model, language) else { continue }
        let options = TranscriptionOptions(language: model.supportsLanguageSelection && language != "none" ? language : nil)
        // The same steps as a dictation in the app: voice detection, trim, normalise, model, clean-up.
        guard let samples = try? AudioProcessing.loadAudioFile(base.appendingPathComponent(file)) else { usage() }
        let seconds = Double(samples.count) / AudioProcessing.sampleRate
        let started = Date()
        let analysis = AudioProcessing.analyzeSpeech(samples)
        var text = ""
        if analysis.hasSpeech {
            let audio = AudioProcessing.normalized(Array(samples[analysis.speechRange]), background: analysis.background)
            let raw = (try? engine.transcribe(audio, options: options)) ?? ""
            text = TextPostProcessor.process(raw, options: PostProcessingOptions())
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        let refWords = WordErrorRate.words(reference)
        let errors = WordErrorRate.errors(reference: refWords, hypothesis: WordErrorRate.words(text))
        totalErrors += errors; totalWords += refWords.count; totalMs += ms; totalAudio += seconds
        clips.append(["file": file, "language": language, "reference": reference, "hypothesis": text,
                      "wer": refWords.isEmpty ? (text.isEmpty ? 0 : 1) : Double(errors) / Double(refWords.count),
                      "ms": ms, "audioSeconds": seconds])
    }
    let summary: [String: Any] = ["model": model.id, "wer": totalWords == 0 ? 0 : Double(totalErrors) / Double(totalWords),
                                  "realtimeFactor": totalAudio == 0 ? 0 : Double(totalMs) / 1000 / totalAudio,
                                  "clips": clips]
    let data = try! JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys])
    print(String(data: data, encoding: .utf8)!)
case "load":
    var modelID: String?
    var file: String?
    while args.count >= 2 {
        switch args.removeFirst() {
        case "--model": modelID = args.removeFirst()
        case "--file": file = args.removeFirst()
        default: usage()
        }
    }
    guard let modelID, let model = ModelCatalog.model(id: modelID), let file else { usage() }
    do {
        let engine = try EngineFactory.load(model, from: URL(fileURLWithPath: file))
        _ = try? engine.transcribe([Float](repeating: 0, count: 16_000), options: TranscriptionOptions(language: "en"))
        print("loaded")
    } catch {
        print("refused: \(error.localizedDescription)")
    }
default:
    usage()
}
