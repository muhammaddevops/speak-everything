import XCTest
@testable import SpeakApp
import SpeakCore
import SpeakTestSupport

/// Problem 7: history storage.
final class HistoryTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ text: String) -> HistoryEntry {
        HistoryEntry(date: Date(), text: text, appName: "Notes", audioSeconds: 1, processingMs: 100, model: "Test", polished: false)
    }

    private func onDisk() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("history.json")) else { return [] }
        return (try? JSONDecoder().decode([HistoryEntry].self, from: data)) ?? []
    }

    func testKeepsTheNewest200() {
        let store = HistoryStore(directory: dir)
        for i in 0..<250 { store.add(entry("entry \(i)")) }
        store.flush()
        XCTAssertEqual(store.entries.count, 200)
        XCTAssertEqual(store.entries.first?.text, "entry 249")
        XCTAssertEqual(onDisk().count, 200)
    }

    func testDeleteAllIsNeverUndoneByAnEarlierSave() {
        for _ in 0..<20 {
            let store = HistoryStore(directory: dir)
            for i in 0..<100 { store.add(entry(String(repeating: "x", count: 2000) + "\(i)")) }
            store.clear()
            store.flush()
            XCTAssertEqual(onDisk().count, 0, "deleted entries came back")
        }
    }

    func testCorruptFileIsKeptAsABackupInsteadOfWiped() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let garbage = Data("{ this is not the history format".utf8)
        try garbage.write(to: dir.appendingPathComponent("history.json"))
        let store = HistoryStore(directory: dir)
        store.add(entry("new"))
        store.flush()
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let backup = try XCTUnwrap(files.first { $0.hasPrefix("history.corrupt-") }, "no backup in \(files)")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(backup)), garbage)
        XCTAssertEqual(onDisk().map(\.text), ["new"])
    }

    func testFilesArePrivateToYou() throws {
        let store = HistoryStore(directory: dir)
        store.add(entry("secret"))
        store.flush()
        let file = try FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("history.json").path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let folder = try FileManager.default.attributesOfItem(atPath: dir.path)
        XCTAssertEqual((folder[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }
}

/// The README's privacy promises, checked with a canary phrase.
final class PrivacyCanaryTests: XCTestCase {
    private let canary = "CANARY7Q"

    override func setUp() { StubURLProtocol.reset() }

    private func filesContaining(_ needle: String, under root: URL) -> [String] {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        var hits: [String] = []
        for case let url as URL in walker {
            if let data = try? Data(contentsOf: url), data.range(of: Data(needle.utf8)) != nil { hits.append(url.lastPathComponent) }
        }
        return hits
    }

    private func newAudioFiles(since start: Date) -> [String] {
        let tmp = FileManager.default.temporaryDirectory
        let audio = Set(["wav", "caf", "aif", "aiff", "m4a", "mp3", "flac", "pcm"])
        guard let walker = FileManager.default.enumerator(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker where audio.contains(url.pathExtension.lowercased()) {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified >= start { found.append(url.path) }
        }
        return found
    }

    func testDictatedWordsGoOnlyWhereTheyShould() throws {
        let start = Date()
        let h = DictationHarness(replies: ["Remember the code \(canary) please."])
        let logs = h.dir.appendingPathComponent("logs")
        Log.configure(directory: logs)
        defer { Log.configure(directory: FileManager.default.temporaryDirectory.appendingPathComponent("speak-tests-log")) }

        XCTAssertEqual(h.dictate(), .pasted("Remember the code \(canary) please."))
        h.history.flush()
        Log.flush()

        XCTAssertEqual(filesContaining(canary, under: logs), [], "dictated text reached the log")
        let prefs = h.settings.defaultsSnapshot()
        XCTAssertFalse("\(prefs)".contains(canary), "dictated text reached the settings")
        XCTAssertEqual(filesContaining(canary, under: h.dir), ["history.json"], "dictated text is stored somewhere besides history")
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertEqual(newAudioFiles(since: start), [], "audio was written to disk")
        let logFile = logs.appendingPathComponent("SpeakEverything.log")
        XCTAssertTrue(FileManager.default.fileExists(atPath: logFile.path), "the log wasn't written at all, so this test proved nothing")
        let mode = (try? FileManager.default.attributesOfItem(atPath: logFile.path)[.posixPermissions]) as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600, "the log is readable by other users")
    }

    func testWithHistoryOffNothingIsStored() {
        let h = DictationHarness(replies: ["Remember the code \(canary) please."]) { $0.keepHistory = false }
        XCTAssertEqual(h.dictate(), .pasted("Remember the code \(canary) please."))
        h.history.flush()
        XCTAssertEqual(filesContaining(canary, under: h.dir), [])
    }

    /// Problem 9: a server's error message can echo the prompt, so it must not be logged.
    func testServerErrorTextIsNotLogged() {
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        Log.configure(directory: logs)
        defer { try? FileManager.default.removeItem(at: logs) }
        Log.error("AI polish skipped: \(LLMPolisher.logDescription(PolishError.server("invalid prompt: Remember the code \(canary)")))")
        Log.flush()
        let log = (try? String(contentsOf: logs.appendingPathComponent("SpeakEverything.log"), encoding: .utf8)) ?? ""
        XCTAssertFalse(log.contains(canary), log)
        XCTAssertTrue(log.contains("AI polish skipped"))
    }
}
