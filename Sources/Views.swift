import AppKit

// MARK: - Small helpers

final class ClosureButton: NSButton {
    var onClick: (() -> Void)?
    private(set) var symbolName: String?

    convenience init(title: String, onClick: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.onClick = onClick
        self.target = self
        self.action = #selector(fire)
        self.bezelStyle = .rounded
    }

    convenience init(symbol: String, tooltip: String? = nil, onClick: @escaping () -> Void) {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip) ?? NSImage()
        self.init(image: image, target: nil, action: nil)
        self.symbolName = symbol
        self.onClick = onClick
        self.target = self
        self.action = #selector(fire)
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.toolTip = tooltip
    }

    @objc private func fire() { onClick?() }
}

/// A horizontal spacer with a definite height, so stack views never stretch a row.
func makeSpacer() -> NSView {
    let view = NSView()
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    view.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return view
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "0 o" }
        let units = ["o", "Ko", "Mo", "Go", "To"]
        var amount = Double(value)
        var index = 0
        while amount >= 1000 && index < units.count - 1 {
            amount /= 1000
            index += 1
        }
        return String(format: index == 0 ? "%.0f %@" : "%.1f %@", amount, units[index])
    }
}

// MARK: - Root view (drag & drop)

final class DropContainerView: NSView {
    var onDropText: ((String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.URL, .fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pasteboard = sender.draggingPasteboard
        if let url = pasteboard.string(forType: .URL) ?? pasteboard.string(forType: .string) {
            onDropText?(url)
            return true
        }
        return false
    }
}

// MARK: - Main window

// The launcher shell lives in LauncherWindow.swift; the queue table and its
// rows stay here so the controller keeps the existing data path.

// MARK: - Job row

/// A small coral progress bar, drawn rather than using the system accent so
/// the queue keeps the launcher's palette.
final class LauncherProgressBar: NSView {
    var value: CGFloat = 0 { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 5)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = bounds.height / 2
        LauncherPalette.track.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        let width = min(max(value, 0), 1) * bounds.width
        guard width > 0 else { return }
        let fill = NSRect(x: bounds.minX, y: bounds.minY,
                          width: max(width, bounds.height), height: bounds.height)
        LauncherPalette.coral.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}

final class JobRowView: NSView {
    private let store = DownloadStore.shared
    private var jobID: UUID?
    private var renderedJobID: UUID?
    private var renderedStatus: JobStatus?

    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let bytesLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let progress = LauncherProgressBar()
    private let spinner = NSProgressIndicator()
    private let thumb = NSImageView()
    private let thumbContainer = NSView()
    private let actions = NSStackView()
    private let qualityRow = NSStackView()
    private let qualityPopup = NSPopUpButton()
    private let startButton = ClosureButton(title: "Démarrer") {}
    /// Tells the window to confirm that this job has just been launched.
    var onLaunch: ((String) -> Void)?
    var debugThumbFrame: NSRect { thumb.convert(thumb.bounds, to: self) }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.05
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -1)

        // Thumbnail
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 8
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = LauncherPalette.thumb.cgColor
        // The row stack stretches its arranged views to the tallest one. Keep
        // the preview at 84 x 48 in a 56 pt container, so it never touches
        // the card; the fixed size is applied in layout().
        thumb.translatesAutoresizingMaskIntoConstraints = true
        thumb.autoresizingMask = []
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(thumb)
        NSLayoutConstraint.activate([
            thumbContainer.widthAnchor.constraint(equalToConstant: 84),
            thumbContainer.heightAnchor.constraint(equalToConstant: 56)
        ])

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = LauncherPalette.ink
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        titleLabel.cell?.wraps = true

        metaLabel.font = .systemFont(ofSize: 10)
        metaLabel.textColor = LauncherPalette.muted
        metaLabel.lineBreakMode = .byTruncatingTail

        bytesLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        bytesLabel.textColor = LauncherPalette.soft

        errorLabel.font = .systemFont(ofSize: 10)
        errorLabel.textColor = .systemRed
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true

        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.isHidden = true
        progress.heightAnchor.constraint(equalToConstant: 5).isActive = true
        progress.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true

        qualityPopup.addItems(withTitles: ["Meilleure"])
        qualityPopup.controlSize = .small
        qualityPopup.target = self
        qualityPopup.action = #selector(qualityChanged)
        startButton.controlSize = .small
        startButton.font = .systemFont(ofSize: 10, weight: .semibold)
        startButton.bezelColor = LauncherPalette.coral
        startButton.attributedTitle = NSAttributedString(
            string: "Démarrer",
            attributes: [.foregroundColor: NSColor.white,
                         .font: NSFont.systemFont(ofSize: 10, weight: .semibold)])
        startButton.onClick = { [weak self] in
            guard let self, let id = self.jobID else { return }
            self.store.start(id: id)
            self.onLaunch?(self.titleLabel.stringValue)
        }
        let qualityLabel = NSTextField(labelWithString: "Qualité")
        qualityLabel.font = .systemFont(ofSize: 10)
        qualityLabel.textColor = LauncherPalette.muted
        qualityPopup.font = .systemFont(ofSize: 10)
        qualityRow.setViews([qualityLabel, qualityPopup, startButton], in: .leading)
        qualityRow.orientation = .horizontal
        qualityRow.spacing = 6
        qualityRow.alignment = .centerY
        qualityRow.isHidden = true

        let progressLine = NSStackView(views: [progress, spinner, bytesLabel])
        progressLine.orientation = .horizontal
        progressLine.spacing = 8
        progressLine.alignment = .centerY
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let text = NSStackView(views: [titleLabel, metaLabel, progressLine, qualityRow, errorLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3

        actions.orientation = .horizontal
        actions.spacing = 2
        actions.alignment = .top
        actions.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let row = NSStackView(views: [thumbContainer, text, makeSpacer(), actions])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = LauncherPalette.card.cgColor
    }

    override func layout() {
        super.layout()
        let size = NSSize(width: 84, height: 48)
        thumb.frame = NSRect(x: (thumbContainer.bounds.width - size.width) / 2,
                             y: (thumbContainer.bounds.height - size.height) / 2,
                             width: size.width, height: size.height)
    }

    func update(job: MediaJob) {
        jobID = job.id
        updateBackground()
        titleLabel.stringValue = job.displayTitle

        var meta: [String] = []
        if !job.host.isEmpty { meta.append(job.host) }
        meta.append(job.status.label)
        if !job.speed.isEmpty { meta.append(job.speed) }
        if !job.eta.isEmpty { meta.append("reste \(job.eta)") }
        metaLabel.stringValue = meta.joined(separator: "  ·  ")

        if let error = job.error, !error.isEmpty {
            errorLabel.stringValue = error
            errorLabel.isHidden = false
        } else {
            errorLabel.isHidden = true
        }

        // Thumbnail
        if let thumbURL = job.thumbnail, let url = URL(string: thumbURL) {
            ThumbnailLoader.shared.load(url) { [weak self] image in
                guard let self, self.jobID == job.id else { return }
                self.thumb.image = image
                self.thumb.contentTintColor = nil
            }
        } else {
            thumb.image = NSImage(systemSymbolName: job.audioOnly ? "music.note" : "film",
                                  accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .regular))
            thumb.contentTintColor = LauncherPalette.soft
        }

        // Progress
        switch job.status {
        case .probing:
            progress.isHidden = true
            bytesLabel.stringValue = ""
            spinner.isHidden = false
            spinner.startAnimation(nil)
        case .downloading, .processing:
            let hasProgress = job.progress > 0
            progress.isHidden = !hasProgress
            progress.value = hasProgress ? CGFloat(job.progress) : 0
            spinner.isHidden = hasProgress
            if hasProgress { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
            var bytes = Format.bytes(job.bytesDownloaded)
            if job.bytesTotal > 0 { bytes += " / " + Format.bytes(job.bytesTotal) }
            if job.progress > 0 { bytes += "  ·  \(Int(job.progress * 100)) %" }
            bytesLabel.stringValue = bytes
        default:
            spinner.isHidden = true
            spinner.stopAnimation(nil)
            progress.isHidden = true
            bytesLabel.stringValue = job.status == .finished ? "Terminé" : ""
        }

        // Quality picker
        if job.status == .needsQuality {
            qualityRow.isHidden = false
            let heights = job.heights
            let cap = store.settings.maxHeight
            let best = cap > 0 ? "Meilleure (\(cap)p max)" : "Meilleure"
            let titles = [best] + heights.map { "\($0)p" }
            if qualityPopup.itemTitles != titles {
                qualityPopup.removeAllItems()
                qualityPopup.addItems(withTitles: titles)
            }
            let selected = job.selectedHeight ?? 0
            if let index = heights.firstIndex(of: selected) {
                qualityPopup.selectItem(at: index + 1)
            } else {
                qualityPopup.selectItem(at: 0)
            }
        } else {
            qualityRow.isHidden = true
        }

        if renderedJobID != job.id || renderedStatus != job.status {
            renderedJobID = job.id
            renderedStatus = job.status
            buildActions(for: job)
        }
    }

    private func updateBackground() {
        layer?.backgroundColor = LauncherPalette.card.cgColor
        layer?.borderWidth = 0
    }

    private func actionButton(_ symbol: String,
                              _ tooltip: String,
                              tint: NSColor = LauncherPalette.muted,
                              onClick: @escaping () -> Void) -> ClosureButton {
        let button = ClosureButton(symbol: symbol, tooltip: tooltip, onClick: onClick)
        button.contentTintColor = tint
        button.image = button.image?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        return button
    }

    private func buildActions(for job: MediaJob) {
        for view in actions.arrangedSubviews {
            actions.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        switch job.status {
        case .downloading, .probing, .processing:
            actions.addArrangedSubview(actionButton("xmark.circle", "Annuler") { [weak self] in
                self?.store.cancel(id: job.id)
            })
        case .finished:
            actions.addArrangedSubview(actionButton("magnifyingglass", "Afficher dans le Finder") { [weak self] in
                self?.store.reveal(id: job.id)
            })
        case .failed, .cancelled:
            actions.addArrangedSubview(actionButton("globe", "Ouvrir dans l'extraction guidée") {
                GuidedBrowserController.shared.show(initialURL: job.pageURL ?? job.url)
            })
            actions.addArrangedSubview(actionButton("arrow.clockwise", "Réessayer",
                                                     tint: LauncherPalette.coral) { [weak self] in
                guard let self else { return }
                self.store.retry(id: job.id)
                self.onLaunch?(self.titleLabel.stringValue)
            })
        case .queued:
            actions.addArrangedSubview(actionButton("play.circle", "Démarrer",
                                                     tint: LauncherPalette.coral) { [weak self] in
                guard let self else { return }
                self.store.start(id: job.id)
                self.onLaunch?(self.titleLabel.stringValue)
            })
        case .needsQuality:
            break
        }

        actions.addArrangedSubview(actionButton("trash", "Retirer de la file") { [weak self] in
            self?.store.remove(id: job.id)
        })
    }

    @objc private func qualityChanged() {
        guard let id = jobID else { return }
        let index = qualityPopup.indexOfSelectedItem
        if index <= 0 {
            store.setHeight(id, 0)
        } else if let job = store.jobs.first(where: { $0.id == id }), index - 1 < job.heights.count {
            store.setHeight(id, job.heights[index - 1])
        }
    }

}

// MARK: - Thumbnail cache

final class ThumbnailLoader {
    static let shared = ThumbnailLoader()
    private let cache = NSCache<NSURL, NSImage>()

    func load(_ url: URL, completion: @escaping (NSImage?) -> Void) {
        if let cached = cache.object(forKey: url as NSURL) {
            completion(cached)
            return
        }
        var request = URLRequest(url: url)
        request.setValue(AppSettings.defaultUA, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self?.cache.setObject(image, forKey: url as NSURL)
            DispatchQueue.main.async { completion(image) }
        }.resume()
    }
}
