import Foundation
import SpeakCore

// speak-cli: exercise the SpeakEverything pipeline from the terminal.
//
//   speak-cli models
//   speak-cli transcribe [--model <id>] [--language <code>] [--raw] [--polish <ollama-model>] <audio>...
//   speak-cli bench <audio>...

func usage() -> Never {
    print("""
    usage:
      speak-cli models
      speak-cli transcribe [--model <id>] [--language <code>] [--vocab "a,b"] [--raw] [--polish <ollama-model>] <audio>...
      speak-cli bench <audio>...
    """)
    exit(2)
}

func load(_ model: ModelInfo) -> TranscriptionEngine {
    let url = ModelCatalog.localURL(for: model)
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
guard let command = args.first else { usage() }
args.removeFirst()

switch command {
case "models":
    for model in ModelCatalog.all {
        let mark = ModelCatalog.isInstalled(model) ? "installed" : "not installed"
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
    for model in ModelCatalog.all where ModelCatalog.isInstalled(model) {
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

default:
    usage()
}
