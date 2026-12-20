import AppKit
import SwiftUI

/// Renders the overlay states and the main windows to PNG files (used for the README).
/// Reached only through the test host (`SpeakEverythingTestHost --snapshots <dir>`), which passes
/// fake services and temporary data, so a screenshot can never show real dictations.
enum Snapshots {
    @MainActor
    static func render(to dir: URL, services: SystemServices, options: AppOptions) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let settings = AppSettings(defaults: options.defaults)
        let history = HistoryStore(directory: options.dataDirectory)
        for (text, app) in [("Let's move the stand-up to 10:30 tomorrow.", "Slack"),
                            ("Thanks for the update, I'll review the draft this afternoon.", "Mail")] {
            history.add(HistoryEntry(date: Date(), text: text, appName: app, audioSeconds: 3.2,
                                     processingMs: 140, model: settings.selectedModel.displayName, polished: false))
        }
        let engineHost = EngineHost(modelsDirectory: options.modelsDirectory)
        let downloader = ModelDownloader(modelsDirectory: options.modelsDirectory)
        let controller = DictationController(settings: settings, engineHost: engineHost, history: history,
                                             presenter: OverlayController(), services: services)

        func overlay(_ mode: OverlayModel.Mode) -> some View {
            let model = OverlayModel()
            model.mode = mode
            model.levels = (0..<OverlayModel.barCount).map { i in CGFloat(0.25 + 0.7 * abs(sin(Double(i) * 0.7))) }
            // Something behind the black pill to show it against: light grey, or mid grey in dark mode.
            let backdrop = NSColor(name: nil) { appearance in
                NSColor(white: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? 0.32 : 0.75, alpha: 1)
            }
            return OverlayView(model: model)
                .padding(20)
                .background(Color(nsColor: backdrop))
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
        // Each tab's contents without the tab bar: its glass doesn't draw off screen in dark mode.
        func tab<V: View>(_ view: V, _ name: String) {
            save(env(view.frame(width: 660, height: 532)), "settings-\(name)", to: dir)
        }
        tab(GeneralSettingsView(), "general")
        tab(ModelsSettingsView(), "models")
        tab(WritingSettingsView(), "writing")
        tab(DictionarySettingsView(), "dictionary")
        tab(HistorySettingsView(), "history")
        tab(AboutSettingsView(), "about")
    }

    /// Saves `name.png` in light mode and `name-dark.png` in dark mode. Each sits on the window's
    /// own background with rounded corners, so it reads on a light or a dark web page.
    private static func save<V: View>(_ view: V, _ name: String, to dir: URL) {
        for (appearance, suffix) in [(NSAppearance.Name.aqua, ""), (.darkAqua, "-dark")] {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            let framed = view
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
                .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
            // Some controls (the settings tab bar) draw with the app's appearance, not the window's.
            guard let look = NSAppearance(named: appearance) else { continue }
            NSApp.appearance = look
            defer { NSApp.appearance = nil }
            let hosting = NSHostingView(rootView: framed)
            let size = hosting.fittingSize
            hosting.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = look
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            look.performAsCurrentDrawingAppearance { hosting.cacheDisplay(in: hosting.bounds, to: rep) }
            try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name)\(suffix).png"))
        }
    }
}
