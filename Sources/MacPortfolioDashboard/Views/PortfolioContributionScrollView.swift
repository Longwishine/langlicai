import AppKit
import QuartzCore
import SwiftUI

struct PortfolioContributionScrollView<Content: View>: NSViewRepresentable {
    let contentHeight: CGFloat
    @ViewBuilder let content: () -> Content

    func makeNSView(context: Context) -> PortfolioContributionNativeScrollView {
        let scrollView = PortfolioContributionNativeScrollView()
        scrollView.setContent(AnyView(content()), height: contentHeight)
        return scrollView
    }

    func updateNSView(_ nsView: PortfolioContributionNativeScrollView, context: Context) {
        nsView.setContent(AnyView(content()), height: contentHeight)
    }
}

@MainActor
final class PortfolioContributionNativeScrollView: NSScrollView {
    private let document = FlippedContributionDocumentView()
    private let hosting = NSHostingView(rootView: AnyView(EmptyView()))
    private let indicator = CALayer()
    private var requestedHeight: CGFloat = 0
    private var boundsObserver: NSObjectProtocol?
    private var hideIndicator: DispatchWorkItem?
    private var lastOrigin = NSPoint.zero

    var indicatorOpacity: Float { indicator.opacity }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        borderType = .noBorder
        // Disable native scrollers completely, including the legacy always-on
        // scrollbar selected by some mice or system appearance preferences.
        hasVerticalScroller = false
        hasHorizontalScroller = false
        autohidesScrollers = true
        contentView.postsBoundsChangedNotifications = true
        documentView = document
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        document.addSubview(hosting)
        wantsLayer = true
        indicator.backgroundColor = NSColor.white.withAlphaComponent(0.4).cgColor
        indicator.cornerRadius = 2
        indicator.opacity = 0
        indicator.zPosition = 1000
        indicator.actions = ["opacity": NSNull(), "position": NSNull(), "bounds": NSNull()]
        layer?.addSublayer(indicator)
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.didScroll() }
        }
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        hideIndicator?.cancel()
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
    }

    func setContent(_ content: AnyView, height: CGFloat) {
        hosting.rootView = AnyView(content.environment(\.colorScheme, .dark))
        requestedHeight = height
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = NSSize(width: contentView.bounds.width, height: max(requestedHeight, contentView.bounds.height))
        if document.frame.size != size {
            document.setFrameSize(size)
            hosting.frame = document.bounds
        }
        updateIndicatorFrame()
    }

    private func updateIndicatorFrame() {
        let viewport = contentView.bounds.height
        let height = max(viewport, requestedHeight)
        let thumbHeight = min(viewport, max(24, viewport * viewport / max(1, height)))
        let progress = min(1, max(0, contentView.bounds.minY / max(1, height - viewport)))
        let travel = viewport - thumbHeight
        let y = isFlipped ? contentView.frame.minY + progress * travel
            : contentView.frame.maxY - thumbHeight - progress * travel
        // Convert view coordinates to backing-layer coordinates so the thumb
        // follows the content on both flipped and non-flipped AppKit surfaces.
        indicator.frame = convertToLayer(CGRect(x: contentView.frame.maxX - 5, y: y, width: 4, height: thumbHeight))
        if height <= viewport { indicator.opacity = 0 }
    }

    private func didScroll() {
        let origin = contentView.bounds.origin
        guard abs(origin.y - lastOrigin.y) > 0.5 else { return }
        lastOrigin = origin
        updateIndicatorFrame()
        guard requestedHeight > contentView.bounds.height else { return }
        hideIndicator?.cancel()
        indicator.removeAnimation(forKey: "hide")
        indicator.opacity = 1
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.2
            self.indicator.opacity = 0
            self.indicator.add(fade, forKey: "hide")
        }
        hideIndicator = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }
}

private final class FlippedContributionDocumentView: NSView {
    override var isFlipped: Bool { true }
}
