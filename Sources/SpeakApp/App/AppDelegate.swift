import AppKit
import Combine
import SpeakCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services: SystemServices
    private let options: AppOptions
    private let settings: AppSettings
    private let history: HistoryStore
    private let engineHost: EngineHost
    private let downloader: ModelDownloader
    /// The pill. A headless app (the test host) gets none, so tests never draw on your screen.
    private let overlay: FeedbackPresenter
    private let windows = WindowManager()
    private(set) var controller: DictationController!
    private var statusBar: StatusBarController?
    private var cancellables = Set<AnyCancellable>()

    init(services: SystemServices, options: AppOptions) {
        self.services = services
        self.options = options
        settings = AppSettings(defaults: options.defaults)
        history = HistoryStore(directory: options.dataDirectory)
        engineHost = EngineHost(modelsDirectory: options.modelsDirectory)
        downloader = ModelDownloader(modelsDirectory: options.modelsDirectory)
        overlay = options.headless ? NoOverlay() : OverlayController()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !options.headless, handOffToRunningInstance() { return }

        NSApp.setActivationPolicy(.accessory)
        installMainMenu()

        controller = DictationController(settings: settings, engineHost: engineHost, history: history,
                                         presenter: overlay, services: services)
        if !options.headless {
            configureWindows()
            statusBar = StatusBarController(controller: controller, settings: settings, engineHost: engineHost, windows: windows)
        }

        controller.onNeedsAttention = { [weak self] reason in
            guard let self, !self.options.headless else { return }
            switch reason {
            case .microphone, .accessibility: self.windows.showOnboarding()
            case .model: self.settings.onboardingCompleted ? self.windows.showSettings(.models) : self.windows.showOnboarding()
            }
        }

        controller.onOutcome = { outcome in
            let info: [String: String]
            switch outcome {
            case .pasted: info = ["outcome": "pasted"]
            case .copied(_, let note): info = ["outcome": "copied", "note": note]
            case .nothing(let note): info = ["outcome": "nothing", "note": note]
            }
            NotificationCenter.default.post(name: SpeakApp.dictationFinishedNotification, object: nil, userInfo: info)
        }

        downloader.onInstalled = { [weak self] model in
            guard let self, model.id == self.settings.modelID else { return }
            self.engineHost.ensureLoaded(model)
        }
        settings.$modelID
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] id in
                guard let self, let model = ModelCatalog.model(id: id) else { return }
                self.engineHost.ensureLoaded(model)
            }
            .store(in: &cancellables)

        controller.startHotkeys()
        engineHost.ensureLoaded(settings.selectedModel)

        let permissions = services.permissions
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        Log.info("SpeakEverything \(version) launched · mic \(permissions.microphoneGranted) · accessibility \(permissions.accessibilityGranted) · model \(settings.modelID)")

        if !options.headless,
           !settings.onboardingCompleted || !permissions.allGranted || !engineHost.isInstalled(settings.selectedModel) {
            windows.showOnboarding()
        }
        NotificationCenter.default.post(name: SpeakApp.didLaunchNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        engineHost.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !options.headless else { return false }
        windows.showSettings()
        return true
    }

    private func configureWindows() {
        windows.settingsContent = { [unowned self] in
            AnyView(
                SettingsView(navigation: self.windows.navigation)
                    .environmentObject(self.settings)
                    .environmentObject(self.downloader)
                    .environmentObject(self.engineHost)
                    .environmentObject(self.history)
                    .environmentObject(self.controller)
            )
        }
        windows.onboardingContent = { [unowned self] in
            AnyView(
                OnboardingView(onDone: { [weak self] in self?.windows.closeOnboarding() })
                    .environmentObject(self.settings)
                    .environmentObject(self.downloader)
                    .environmentObject(self.engineHost)
                    .environmentObject(self.controller)
            )
        }
    }

    /// Only one copy may own the keyboard tap.
    private func handOffToRunningInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0 != NSRunningApplication.current }
        guard let other = others.first else { return false }
        other.activate()
        NSApp.terminate(nil)
        return true
    }

    /// Accessory apps have no visible menu bar, but the Edit menu is still what makes ⌘C/⌘V/⌘A
    /// work inside our own text fields (including the "Try it" box).
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit SpeakEverything", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }
}

/// Shows nothing: for a headless app.
private final class NoOverlay: FeedbackPresenter {
    func show(_ mode: OverlayModel.Mode) {}
    func flash(_ text: String, symbol: String, duration: TimeInterval) {}
    func hide() {}
    func pushLevel(_ level: Float) {}
}
