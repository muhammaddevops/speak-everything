import AppKit
import Combine
import SpeakCore

/// The menu bar icon and its menu.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let controller: DictationController
    private let settings: AppSettings
    private let engineHost: EngineHost
    private let windows: WindowManager
    private var cancellables = Set<AnyCancellable>()

    init(controller: DictationController, settings: AppSettings, engineHost: EngineHost, windows: WindowManager) {
        self.controller = controller
        self.settings = settings
        self.engineHost = engineHost
        self.windows = windows
        super.init()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.toolTip = "SpeakEverything"
        updateIcon(for: .idle)
        controller.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.updateIcon(for: phase) }
            .store(in: &cancellables)
    }

    private func updateIcon(for phase: DictationController.Phase) {
        guard let button = statusItem.button else { return }
        let symbol: String
        var tint: NSColor?
        switch phase {
        case .idle: symbol = "waveform"
        case .listening: symbol = "waveform.circle.fill"; tint = .systemRed
        case .processing: symbol = "ellipsis.circle"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "SpeakEverything")
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = tint
    }

    private var statusLine: String {
        if !controller.services.permissions.accessibilityGranted || !controller.hotkeyAvailable { return "⚠︎ Needs Accessibility permission" }
        if !controller.services.permissions.microphoneGranted { return "⚠︎ Needs microphone permission" }
        switch engineHost.state {
        case .ready:
            switch settings.activationMode {
            case .holdOrDoubleTap: return "Hold \(settings.trigger.shortLabel) to dictate"
            case .toggle: return "Tap \(settings.trigger.shortLabel) to dictate"
            }
        case .loading(let name): return "Loading \(name)…"
        case .missing: return "⚠︎ Download a speech model"
        case .failed(let message): return "⚠︎ \(message)"
        case .idle: return "Starting…"
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let toggleTitle = controller.isRecording ? "Stop Dictation" : "Start Hands-free Dictation"
        menu.addItem(item(toggleTitle, #selector(toggleDictation)))

        let hasLast = controller.lastTranscript != nil
        let paste = item("Paste Last Transcript", #selector(pasteLast))
        paste.isEnabled = hasLast
        menu.addItem(paste)
        let copy = item("Copy Last Transcript", #selector(copyLast))
        copy.isEnabled = hasLast
        menu.addItem(copy)
        menu.addItem(.separator())

        let modelItem = NSMenuItem(title: "Speech Model", action: nil, keyEquivalent: "")
        let modelMenu = NSMenu()
        for model in ModelCatalog.all where engineHost.isInstalled(model) {
            let entry = item(model.displayName, #selector(selectModel(_:)))
            entry.representedObject = model.id
            entry.state = model.id == settings.modelID ? .on : .off
            modelMenu.addItem(entry)
        }
        if !modelMenu.items.isEmpty { modelMenu.addItem(.separator()) }
        modelMenu.addItem(item("Manage Models…", #selector(openModels)))
        modelItem.submenu = modelMenu
        menu.addItem(modelItem)

        let polish = item("AI Polish (local LLM)", #selector(togglePolish))
        polish.state = settings.polishEnabled ? .on : .off
        menu.addItem(polish)
        menu.addItem(.separator())

        let settingsItem = item("Settings…", #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(item("Setup & Permissions…", #selector(openOnboarding)))
        menu.addItem(.separator())
        let quit = item("Quit SpeakEverything", #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func toggleDictation() { controller.toggleDictation() }
    @objc private func pasteLast() { controller.pasteLastTranscript() }
    @objc private func copyLast() {
        if let text = controller.lastTranscript { controller.copyToClipboard(text) }
    }
    @objc private func selectModel(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { settings.modelID = id }
    }
    @objc private func togglePolish() {
        settings.polishEnabled.toggle()
        if settings.polishEnabled && settings.polishModel.isEmpty { windows.showSettings(.writing) }
    }
    @objc private func openModels() { windows.showSettings(.models) }
    @objc private func openSettings() { windows.showSettings() }
    @objc private func openOnboarding() { windows.showOnboarding() }
    @objc private func quit() { NSApp.terminate(nil) }
}
