import AppKit

/// A borderless, rounded bubble anchored under a toolbar button.
///
/// `NSPopover` reserves a 13 pt transparent shadow margin around its content.
/// When the anchor is near the screen edge, that margin shows as a transparent
/// bar on the right. This window is exactly the size of its body plus a small
/// arrow, so the cream reaches every visible edge.
final class BubbleWindow: NSPanel {
    static let arrowHeight: CGFloat = 8

    private let container: BubbleContainerView

    /// The bubble must take clicks on its buttons and scroll view on the first
    /// press, so it is a real key window while it is open.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(size: NSSize) {
        container = BubbleContainerView(frame: NSRect(origin: .zero,
                                                      size: NSSize(width: size.width,
                                                                   height: size.height + Self.arrowHeight)))
        super.init(contentRect: NSRect(origin: .zero,
                                       size: NSSize(width: size.width,
                                                    height: size.height + Self.arrowHeight)),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .normal
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .none
        contentView = container
    }

    required init?(coder: NSCoder) { fatalError() }

    func setContent(_ view: NSView) {
        container.setContent(view)
    }

    /// Centres the bubble under the anchor and keeps 12 pt inside the screen.
    /// The arrow tip touches the anchor's bottom edge.
    func show(below anchor: NSView, in parent: NSWindow) {
        removeFromParentWindow()
        let anchorInWindow = anchor.convert(anchor.bounds, to: nil)
        let anchorOnScreen = parent.convertToScreen(anchorInWindow)
        let visible = (parent.screen ?? NSScreen.main)?.visibleFrame ?? anchorOnScreen

        var x = anchorOnScreen.midX - frame.width / 2
        x = min(max(visible.minX + 12, x), visible.maxX - frame.width - 12)
        let y = anchorOnScreen.minY - frame.height
        setFrameOrigin(NSPoint(x: x, y: y))
        container.arrowX = min(max(24, anchorOnScreen.midX - x), frame.width - 24)
        parent.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        orderOut(nil)
        removeFromParentWindow()
    }

    private func removeFromParentWindow() {
        parent?.removeChildWindow(self)
    }
}

final class BubbleContainerView: NSView {
    let body = BubbleSurfaceView(frame: .zero)
    let arrow = BubbleArrowView(frame: .zero)
    private var content: NSView?
    var arrowX: CGFloat = 0 {
        didSet { arrow.arrowX = arrowX; arrow.needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(body)
        addSubview(arrow)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        body.frame = NSRect(x: 0, y: 0,
                            width: bounds.width, height: max(0, bounds.height - BubbleWindow.arrowHeight))
        arrow.frame = NSRect(x: 0, y: bounds.height - BubbleWindow.arrowHeight - 1,
                             width: bounds.width, height: BubbleWindow.arrowHeight + 1)
        content?.frame = body.bounds
    }

    func setContent(_ view: NSView) {
        if view.superview !== body {
            view.removeFromSuperview()
            body.addSubview(view)
        }
        content = view
        view.autoresizingMask = []
        view.frame = body.bounds
    }
}

final class BubbleSurfaceView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.masksToBounds = true
        layer?.backgroundColor = LauncherPalette.cream.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// The small triangle that joins the body to the toolbar icon. It is part of
/// the opaque window, not a transparent shadow margin.
final class BubbleArrowView: NSView {
    var arrowX: CGFloat = 24

    override func draw(_ dirtyRect: NSRect) {
        let baseY: CGFloat = 1
        let tipY = bounds.height
        let halfWidth: CGFloat = 10
        let fill = NSBezierPath()
        fill.move(to: NSPoint(x: arrowX - halfWidth, y: baseY))
        fill.line(to: NSPoint(x: arrowX, y: tipY))
        fill.line(to: NSPoint(x: arrowX + halfWidth, y: baseY))
        fill.close()
        LauncherPalette.cream.setFill()
        fill.fill()

        let edge = NSBezierPath()
        edge.move(to: NSPoint(x: arrowX - halfWidth, y: baseY))
        edge.line(to: NSPoint(x: arrowX, y: tipY))
        edge.line(to: NSPoint(x: arrowX + halfWidth, y: baseY))
        NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        edge.lineWidth = 1
        edge.stroke()
    }
}
