import AppKit
import QuartzCore

/// A short-lived overlay that confirms a download has been launched.
/// It appears over the window content, animates in, then fades out alone.
final class LaunchToastView: NSView {
    let titleText: String
    let detailText: String

    private let backdrop = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private var dismissWork: DispatchWorkItem?
    private var isClosing = false

    var preferredHeight: CGFloat { detailText.isEmpty ? 42 : 54 }
    var debugHasSpinner: Bool { spinner.superview != nil && !spinner.isHidden }

    init(title: String, detail: String?) {
        titleText = title
        detailText = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.20
        layer?.shadowRadius = 14
        layer?.shadowOffset = NSSize(width: 0, height: -3)

        // A solid dark capsule reads the same over a white page as over a video;
        // the blur material washed out on light pages.
        backdrop.autoresizingMask = [.width, .height]
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.07,
                                                  blue: 0.09, alpha: 0.97).cgColor
        backdrop.layer?.cornerRadius = 12
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.borderWidth = 1
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        addSubview(backdrop)

        iconView.image = NSImage(systemSymbolName: "arrow.down.circle.fill",
                                 accessibilityDescription: nil)
        iconView.contentTintColor = LauncherPalette.coral
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        iconView.wantsLayer = true
        addSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        detailLabel.stringValue = detailText
        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        detailLabel.lineBreakMode = .byTruncatingMiddle
        detailLabel.isHidden = detailText.isEmpty
        addSubview(detailLabel)

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.appearance = NSAppearance(named: .darkAqua)
        spinner.isDisplayedWhenStopped = false
        addSubview(spinner)
        spinner.startAnimation(nil)

        setAccessibilityRole(.group)
        setAccessibilityLabel(detailText.isEmpty ? title : "\(title), \(detailText)")
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// The overlay is decoration: clicks must reach the list underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let height = bounds.height
        iconView.frame = NSRect(x: 14, y: (height - 22) / 2, width: 22, height: 22)
        spinner.frame = NSRect(x: bounds.width - 30, y: (height - 16) / 2, width: 16, height: 16)
        let textWidth = max(0, bounds.width - 44 - 30 - 10)
        if detailText.isEmpty {
            titleLabel.frame = NSRect(x: 44, y: (height - 17) / 2, width: textWidth, height: 17)
            detailLabel.frame = .zero
        } else {
            titleLabel.frame = NSRect(x: 44, y: 10, width: textWidth, height: 17)
            detailLabel.frame = NSRect(x: 44, y: 28, width: textWidth, height: 14)
        }
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12,
                                   transform: nil)
    }

    /// The arrow drops into place; reduced-motion users get the fade only.
    func playEntrance() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let iconLayer = iconView.layer else { return }
        let bounce = CAKeyframeAnimation(keyPath: "transform.translation.y")
        bounce.values = [6, 0, 1.5, 0]
        bounce.keyTimes = [0, 0.55, 0.8, 1]
        bounce.duration = 0.5
        bounce.timingFunction = CAMediaTimingFunction(name: .easeOut)
        iconLayer.add(bounce, forKey: "launch-bounce")
    }

    func scheduleDismissal(after delay: TimeInterval) {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func dismiss() {
        guard !isClosing else { return }
        isClosing = true
        dismissWork?.cancel()
        guard superview != nil else { return }
        let upward: CGFloat = (superview?.isFlipped ?? false) ? -6 : 6
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.28
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0
            self.animator().frame = self.frame.offsetBy(dx: 0, dy: upward)
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async { self?.removeFromSuperview() }
        })
    }
}

enum LaunchToast {
    static let downloadTitle = "Téléchargement lancé"
    static let pageTitle = "Page ajoutée à la file"

    static func showDownloadStarted(in window: NSWindow?, detail: String?) {
        show(in: window, title: downloadTitle, detail: detail)
    }

    static func showPageQueued(in window: NSWindow?, detail: String?) {
        show(in: window, title: pageTitle, detail: detail)
    }

    static func visible(in window: NSWindow?) -> LaunchToastView? {
        window?.contentView?.subviews.compactMap { $0 as? LaunchToastView }.first
    }

    static func show(in window: NSWindow?, title: String, detail: String? = nil) {
        guard let window, window.isVisible, let content = window.contentView else { return }
        for existing in content.subviews where existing is LaunchToastView {
            existing.removeFromSuperview()
        }

        let toast = LaunchToastView(title: title, detail: detail)
        let height = toast.preferredHeight
        let available = content.bounds.width > 0 ? content.bounds.width : 340
        let width = min(340, max(230, available - 32))
        // Keep the confirmation clear of the compact bottom bar.
        let finalFrame = NSRect(x: max(12, (content.bounds.width - width) / 2),
                                y: content.isFlipped
                                    ? max(12, content.bounds.height - height - 36)
                                    : 48,
                                width: width,
                                height: height)
        let offset: CGFloat = content.isFlipped ? 12 : -12
        toast.frame = finalFrame.offsetBy(dx: 0, dy: offset)
        toast.alphaValue = 0
        toast.autoresizingMask = [.minXMargin, .maxXMargin]
        content.addSubview(toast)
        toast.layoutSubtreeIfNeeded()
        toast.playEntrance()

        let announcement = toast.detailText.isEmpty
            ? toast.titleText
            : "\(toast.titleText), \(toast.detailText)"
        NSAccessibility.post(element: toast,
                             notification: .announcementRequested,
                             userInfo: [.announcement: announcement,
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])

        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toast.animator().alphaValue = 1
            toast.animator().frame = finalFrame
        }
        toast.scheduleDismissal(after: 1.7)
    }
}
