import AppKit
import Combine
import SwiftUI

enum SettingsTab: Hashable {
    case general, models, writing, dictionary, history, about
}

final class SettingsNavigation: ObservableObject {
    @Published var tab: SettingsTab = .general
}

/// Creates and re-uses the Settings and Setup windows. The app has no Dock icon, so windows
/// are brought forward explicitly.
final class WindowManager {
    let navigation = SettingsNavigation()
    var settingsContent: (() -> AnyView)?
    var onboardingContent: (() -> AnyView)?

    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    func showSettings(_ tab: SettingsTab? = nil) {
        if let tab { navigation.tab = tab }
        if settingsWindow == nil, let content = settingsContent {
            settingsWindow = makeWindow(title: "SpeakEverything Settings", content: content())
        }
        present(settingsWindow)
    }

    func showOnboarding() {
        if onboardingWindow == nil, let content = onboardingContent {
            onboardingWindow = makeWindow(title: "Set up SpeakEverything", content: content())
        }
        present(onboardingWindow)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
    }

    private func makeWindow(title: String, content: AnyView) -> NSWindow {
        let controller = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
