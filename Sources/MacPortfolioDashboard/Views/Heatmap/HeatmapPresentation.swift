import AppKit
import Observation
import SwiftUI

/// Own only the full-screen transition requested by the map. Preserve a window that was already full screen.
@MainActor @Observable
final class HeatmapPresentation {
    var columns: NavigationSplitViewVisibility = .automatic
    enum Mode { case normal, window, screen }
    private(set) var mode = Mode.normal
    var expanded: Bool { mode != .normal }
    private var previousColumns: NavigationSplitViewVisibility = .automatic
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var enteredFullScreen = false
    @ObservationIgnored private var restoreChrome: (() -> Void)?

    func expand(in target: NSWindow?, mode requested: Mode = .screen) {
        guard requested != .normal, mode != requested else { return }
        if !expanded {
            previousColumns = columns
            columns = .detailOnly
            window = target
            if let target {
                let fullSize = target.styleMask.contains(.fullSizeContentView)
                let title = target.titleVisibility
                let transparent = target.titlebarAppearsTransparent
                let separator = target.titlebarSeparatorStyle
                let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
                let hidden = buttons.map { target.standardWindowButton($0)?.isHidden ?? false }
                restoreChrome = { [weak target] in
                    guard let target else { return }
                    if !fullSize { target.styleMask.remove(.fullSizeContentView) }
                    target.titleVisibility = title
                    target.titlebarAppearsTransparent = transparent
                    target.titlebarSeparatorStyle = separator
                    for (button, wasHidden) in zip(buttons, hidden) {
                        target.standardWindowButton(button)?.isHidden = wasHidden
                    }
                }
                target.styleMask.insert(.fullSizeContentView)
                target.titleVisibility = .hidden
                target.titlebarAppearsTransparent = true
                target.titlebarSeparatorStyle = .none
                for button in buttons { target.standardWindowButton(button)?.isHidden = true }
            }
        }
        mode = requested
        if requested == .screen, let window, !window.styleMask.contains(.fullScreen) {
            enteredFullScreen = true
            window.toggleFullScreen(nil)
        }
    }

    func windowWillExit(_ target: NSWindow?) {
        guard let target, target === window else { return }
        enteredFullScreen = false
        restore()
    }

    func restore() {
        guard expanded else { return }
        let exitWindow = enteredFullScreen ? window : nil
        enteredFullScreen = false
        mode = .normal
        columns = previousColumns
        restoreChrome?()
        restoreChrome = nil
        window = nil
        if let exitWindow, exitWindow.styleMask.contains(.fullScreen) {
            exitWindow.toggleFullScreen(nil)
        }
    }
}

/// The split view reserves its own title-bar inset. Attach the expanded map directly
/// to the window so that layout and hit testing use the same full-size bounds.
struct HeatmapWindowLayer: NSViewRepresentable {
    let content: AnyView

    final class Anchor: NSView {
        let panel = NSHostingView(rootView: AnyView(EmptyView()))

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            panel.removeFromSuperview()
            guard let container = window?.contentView else { return }
            panel.sizingOptions = []
            panel.safeAreaRegions = []
            panel.frame = container.bounds
            panel.autoresizingMask = [.width, .height]
            container.addSubview(panel, positioned: .above, relativeTo: nil)
        }

        func detach() {
            panel.removeFromSuperview()
            panel.rootView = AnyView(EmptyView())
        }
    }

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.panel.rootView = content }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.detach() }
}

// SwiftUI exit commands depend on the current focus chain. Limit Escape to the
// window containing the expanded map, even if no SwiftUI button has focus.
struct HeatmapEscapeHandler: NSViewRepresentable {
    let exit: () -> Void

    func makeNSView(context: Context) -> EscapeView {
        let view = EscapeView()
        view.exit = exit
        return view
    }

    func updateNSView(_ view: EscapeView, context: Context) { view.exit = exit }

    static func dismantleNSView(_ view: EscapeView, coordinator: ()) {
        view.stop()
        view.exit = nil
    }

    final class EscapeView: NSView {
        var exit: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53, let self, let window = self.window,
                      event.window === window, window.isKeyWindow, window.attachedSheet == nil,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                else { return event }
                if !event.isARepeat { self.exit?() }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

enum HeatmapSession {
    static func title(at date: Date) -> String {
        if USMarketCalendar.weekendPerpInterval(containing: date) != nil { return "周末" }
        switch USMarketHours.session(at: date) {
        case .regular: return "盘中"
        case .premarket: return "盘前"
        case .postmarket: return "盘后"
        case .overnight: return "夜盘"
        case .closed: return "休市"
        }
    }
}
