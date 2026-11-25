import AppKit
import Darwin
import SpeakApp
import SpeakCore
import SpeakTestSupport

// A test-only stand-in for SpeakEverything. It runs the real app logic (dictation flow, speech
// engine, clean-up, clipboard handling, quit path) with fake system services, temporary data and
// no menu bar item, so it can be driven from scripts without permissions or prompts. It has no
// bundle identifier, so it can never touch the real app's permission entries. Never shipped.
//
//   SpeakEverythingTestHost [--model <id>] [--models-dir <dir>]   then commands on stdin:
//     dictate <audio file>   prints OUTCOME pasted|copied|nothing [note] and PASTED <json text>
//     memory                 prints MEMORY <bytes> (physical footprint)
//     windows                prints how many windows it has made (must be 0)
//     quit                   quits through the normal NSApp.terminate path
//   SpeakEverythingTestHost --snapshots <dir>   renders README screenshots with sample data

setvbuf(stdout, nil, _IOLBF, 0)

func emit(_ line: String) {
    print(line)
    fflush(stdout)
}

func json(_ text: String) -> String {
    let data = try? JSONSerialization.data(withJSONObject: [text], options: [])
    let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
    return String(array.dropFirst().dropLast())
}

func physicalFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

var arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}

let scratch = FileManager.default.temporaryDirectory
    .appendingPathComponent("SpeakEverythingTestHost-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
let suiteName = "io.github.muhammaddevops.speakeverything.testhost.\(ProcessInfo.processInfo.processIdentifier)"
let defaults = UserDefaults(suiteName: suiteName)!
defaults.set(true, forKey: "onboardingCompleted")
defaults.set(false, forKey: "playSounds")
defaults.set(option("--model") ?? ModelCatalog.defaultModel.id, forKey: "modelID")

let options = AppOptions(defaults: defaults,
                         dataDirectory: scratch.appendingPathComponent("data", isDirectory: true),
                         modelsDirectory: option("--models-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
                             ?? ModelCatalog.modelsDirectory,
                         logDirectory: scratch.appendingPathComponent("logs", isDirectory: true),
                         headless: true)
let (services, parts) = SystemServices.fakes()
emit("SCRATCH \(scratch.path)")

func cleanUp() {
    defaults.removePersistentDomain(forName: suiteName)
    try? FileManager.default.removeItem(at: scratch)
}

if let dir = option("--snapshots") {
    _ = NSApplication.shared
    MainActor.assumeIsolated {
        SpeakApp.renderSnapshots(to: URL(fileURLWithPath: dir, isDirectory: true), services: services, options: options)
    }
    cleanUp()
    emit("SNAPSHOTS \(dir)")
    exit(0)
}

let finished = DispatchSemaphore(value: 0)
var lastPaste: String?
parts.keyPoster.onPaste = { lastPaste = $0 }

NotificationCenter.default.addObserver(forName: SpeakApp.dictationFinishedNotification, object: nil, queue: .main) { note in
    let info = note.userInfo as? [String: String] ?? [:]
    let outcome = info["outcome"] ?? "unknown"
    emit("OUTCOME \(outcome)" + (info["note"].map { " \($0)" } ?? ""))
    if outcome == "pasted" || outcome == "copied" {
        emit("PASTED \(json(outcome == "pasted" ? lastPaste ?? "" : parts.pasteboard.string(forType: .string) ?? ""))")
    }
    finished.signal()
}
NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
    cleanUp()
}

NotificationCenter.default.addObserver(forName: SpeakApp.didLaunchNotification, object: nil, queue: .main) { _ in
    emit("READY")
    Thread.detachNewThread {
        while let line = readLine() {
            let parts2 = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard let command = parts2.first else { continue }
            switch command {
            case "dictate":
                guard parts2.count == 2 else { emit("ERROR dictate needs a file"); continue }
                do {
                    let samples = try AudioProcessing.loadAudioFile(URL(fileURLWithPath: parts2[1]))
                    DispatchQueue.main.sync {
                        lastPaste = nil
                        parts.audio.nextSamples = samples
                        parts.hotkeys.send(.triggerDown)
                    }
                    Thread.sleep(forTimeInterval: 0.3) // a held key, not a tap
                    DispatchQueue.main.sync { _ = parts.hotkeys.send(.triggerUp) }
                    if finished.wait(timeout: .now() + 120) == .timedOut { emit("ERROR timed out") }
                } catch {
                    emit("ERROR \(error.localizedDescription)")
                }
            case "memory":
                emit("MEMORY \(physicalFootprint())")
            case "windows":
                // Every window this process has made, shown or not. Tests must make none.
                DispatchQueue.main.sync { emit("WINDOWS \(NSApp.windows.count)") }
            case "quit":
                DispatchQueue.main.async { NSApp.terminate(nil) }
                return
            default:
                emit("ERROR unknown command \(command)")
            }
        }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}

SpeakApp.run(services: services, options: options)
