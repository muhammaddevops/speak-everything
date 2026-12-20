import AppKit
import Combine
import SwiftUI

final class OverlayModel: ObservableObject {
    enum Mode: Equatable {
        case hidden
        case listening(handsFree: Bool)
        case processing
        case message(String, symbol: String)
    }

    static let barCount = 24

    @Published var mode: Mode = .hidden
    @Published var levels: [CGFloat] = Array(repeating: 0, count: OverlayModel.barCount)

    func push(_ level: Float) {
        guard case .listening = mode else { return }
        var next = levels
        next.removeFirst()
        next.append(CGFloat(level))
        levels = next
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: Self.barCount)
    }
}

/// The small floating pill at the bottom of the screen. It never takes focus or mouse clicks, so
/// the app you are dictating into stays active.
final class OverlayController {
    let model = OverlayModel()
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var orderOutWork: DispatchWorkItem?
    private let size = NSSize(width: 300, height: 64)

    func show(_ mode: OverlayModel.Mode) {
        hideWork?.cancel()
        orderOutWork?.cancel()
        let panel = ensurePanel()
        if !panel.isVisible {
            position(panel)
            panel.orderFrontRegardless()
        }
        if case .listening = mode, !isListening { model.resetLevels() }
        model.mode = mode
    }

    func flash(_ text: String, symbol: String, duration: TimeInterval = 1.6) {
        show(.message(text, symbol: symbol))
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        model.mode = .hidden
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.model.mode == .hidden else { return }
            self.panel?.orderOut(nil)
        }
        orderOutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private var isListening: Bool {
        if case .listening = model.mode { return true }
        return false
    }

    /// Where the pill sits. An app in full screen has a Space of its own, drawn above the status
    /// bar level, so the pill needs the screen-saver level and permission to join other apps'
    /// Spaces, or it is hidden behind the app you are dictating into.
    static let level: NSWindow.Level = .screenSaver
    static let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications,
                                                        .fullScreenAuxiliary, .stationary, .ignoresCycle]

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = Self.level
        panel.collectionBehavior = Self.behavior
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: OverlayView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        self.panel = panel
        return panel
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 18))
    }
}

struct OverlayView: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        ZStack {
            if model.mode != .hidden {
                pill
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(width: 300, height: 64)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: model.mode)
    }

    private var pill: some View {
        content
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.86))
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    }

    @ViewBuilder
    private var content: some View {
        switch model.mode {
        case .listening(let handsFree):
            HStack(spacing: 10) {
                PulsingDot()
                Waveform(levels: model.levels)
                if handsFree {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .help("Hands-free: press the key again to finish, Esc to cancel")
                }
            }
        case .processing:
            HStack(spacing: 8) {
                ThinkingDots()
                Text("Transcribing")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
        case .message(let text, let symbol):
            HStack(spacing: 7) {
                Image(systemName: symbol)
                Text(text)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.9))
        case .hidden:
            EmptyView()
        }
    }
}

private struct Waveform: View {
    let levels: [CGFloat]

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: 2.5, height: max(3, min(1, level) * 22))
            }
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}

private struct PulsingDot: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
                .opacity(0.55 + 0.45 * (0.5 + 0.5 * sin(t * 4)))
        }
    }
}

private struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.white)
                        .frame(width: 5, height: 5)
                        .opacity(0.3 + 0.7 * max(0, sin(t * 6 - Double(i) * 0.9)))
                }
            }
        }
    }
}

extension OverlayController: FeedbackPresenter {
    func pushLevel(_ level: Float) {
        model.push(level)
    }
}
