import AppKit
import SwiftUI

/// Developer tool: `SPEAK_SNAPSHOT_DIR=/tmp/shots SpeakEverything.app/Contents/MacOS/SpeakEverything`
/// renders the overlay states and the main windows to PNG files (used for the README) and quits.
enum Snapshots {
    static func render(to directory: String,
                       settings: AppSettings,
                       downloader: ModelDownloader,
                       engineHost: EngineHost,
                       history: HistoryStore,
                       controller: DictationController,
                       navigation: SettingsNavigation) {
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func overlay(_ mode: OverlayModel.Mode) -> some View {
            let model = OverlayModel()
            model.mode = mode
            model.levels = (0..<OverlayModel.barCount).map { i in CGFloat(0.25 + 0.7 * abs(sin(Double(i) * 0.7))) }
            return OverlayView(model: model)
                .padding(20)
                .background(Color(white: 0.75))
        }

        func env<V: View>(_ view: V) -> some View {
            view
                .environmentObject(settings)
                .environmentObject(downloader)
                .environmentObject(engineHost)
                .environmentObject(history)
                .environmentObject(controller)
        }

        save(overlay(.listening(handsFree: false)), "overlay-listening", to: dir)
        save(overlay(.listening(handsFree: true)), "overlay-handsfree", to: dir)
        save(overlay(.processing), "overlay-processing", to: dir)
        save(overlay(.message("No speech detected", symbol: "waveform.slash")), "overlay-message", to: dir)
        save(env(OnboardingView(onDone: {})), "onboarding", to: dir)
        for (tab, name) in [(SettingsTab.general, "general"), (.models, "models"), (.writing, "writing"),
                            (.dictionary, "dictionary"), (.history, "history"), (.about, "about")] {
            navigation.tab = tab
            save(env(SettingsView(navigation: navigation)), "settings-\(name)", to: dir)
        }
    }

    private static func save<V: View>(_ view: V, _ name: String, to dir: URL) {
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
