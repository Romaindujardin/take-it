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

final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSToolbarDelegate {
    private let store = DownloadStore.shared
    private let tableView = NSTableView()
    private let urlField = NSTextField()
    private let bannerLabel = NSTextField(labelWithString: "")
    private let warningRow = NSStackView()
    private let countLabel = NSTextField(labelWithString: "")
    private let activityLabel = NSTextField(labelWithString: "")
    private var clearFinishedButton: NSButton?
    private var historyButton: NSButton?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Take It"
        window.minSize = NSSize(width: 800, height: 480)
        super.init(window: window)
        window.setFrameAutosaveName("TakeItMainWindow")
        buildToolbar()
        buildContent()
        window.center()
        store.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildToolbar() {
        let toolbar = NSToolbar(identifier: "TakeItToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window?.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.guidedBrowser, .downloadFolder, .flexibleSpace, .settings]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        switch itemIdentifier {
        case .guidedBrowser:
            item.label = "Extraction guidée"
            item.image = NSImage(systemSymbolName: "safari", accessibilityDescription: "Extraction guidée")
            item.target = self
            item.action = #selector(openGuided)
        case .downloadFolder:
            item.label = "Dossier"
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "Dossier")
            item.target = self
            item.action = #selector(openFolder)
        case .settings:
            item.label = "Réglages"
            item.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Réglages")
            item.target = self
            item.action = #selector(openSettings)
        default:
            return nil
        }
        return item
    }

    private func buildContent() {
        let container = DropContainerView()
        container.onDropText = { [weak self] text in
            self?.enqueueAndToast(text)
        }

        // Title
        let title = NSTextField(labelWithString: "Take It")
        title.font = .systemFont(ofSize: 22, weight: .bold)
        let subtitle = NSTextField(labelWithString: "Colle un lien, ou glisse-le ici. Vidéo, audio, HLS, page web.")
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1

        activityLabel.font = .systemFont(ofSize: 11)
        activityLabel.textColor = .secondaryLabelColor
        activityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        activityLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true

        let titleRow = NSStackView(views: [titleStack, makeSpacer(), activityLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY

        // URL input
        urlField.placeholderString = "https://…  (vidéo, audio, HLS, page web)"
        urlField.target = self
        urlField.action = #selector(addFromField)
        urlField.font = .systemFont(ofSize: 13)

        let pasteButton = ClosureButton(title: "Coller") { [weak self] in self?.pasteAndAdd() }
        let addButton = ClosureButton(title: "Télécharger") { [weak self] in self?.addFromField() }
        addButton.keyEquivalent = "\r"
        addButton.bezelColor = .controlAccentColor

        let inputRow = NSStackView(views: [urlField, pasteButton, addButton])
        inputRow.orientation = .horizontal
        inputRow.spacing = 8
        urlField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        bannerLabel.font = .systemFont(ofSize: 11)
        bannerLabel.textColor = .systemRed
        bannerLabel.isHidden = true

        // Missing yt-dlp warning
        let warningIcon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                                     accessibilityDescription: nil) ?? NSImage())
        warningIcon.contentTintColor = .systemOrange
        let warningText = NSTextField(labelWithString: "yt-dlp est absent : seuls les fichiers directs et les flux HLS/DASH seront téléchargeables.")
        warningText.font = .systemFont(ofSize: 11)
        warningText.textColor = .secondaryLabelColor
        let warningButton = ClosureButton(title: "Copier « brew install yt-dlp »") { [weak self] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install yt-dlp", forType: .string)
            self?.store.banner = "Commande copiée. Colle-la dans le Terminal, puis relance Take It."
        }
        warningButton.controlSize = .small
        warningButton.font = .systemFont(ofSize: 11)
        warningRow.setViews([warningIcon, warningText, makeSpacer(), warningButton], in: .leading)
        warningRow.orientation = .horizontal
        warningRow.alignment = .centerY
        warningRow.spacing = 8
        warningRow.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
        warningRow.wantsLayer = true
        warningRow.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.12).cgColor
        warningRow.layer?.cornerRadius = 7
        warningRow.isHidden = true

        let header = NSStackView(views: [titleRow, inputRow, bannerLabel, warningRow])
        header.orientation = .vertical
        header.alignment = .leading
        header.spacing = 10
        header.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 14, right: 16)

        // Table
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("job"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 112
        tableView.usesAutomaticRowHeights = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 8)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.postsBoundsChangedNotifications = true

        let emptyStack = NSStackView()
        emptyStack.orientation = .vertical
        emptyStack.spacing = 10
        emptyStack.alignment = .centerX
        let emptyIcon = NSImageView(image: NSImage(systemSymbolName: "tray.and.arrow.down",
                                                   accessibilityDescription: nil) ?? NSImage())
        emptyIcon.contentTintColor = .tertiaryLabelColor
        emptyIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
        let emptyTitle = NSTextField(labelWithString: "File vide")
        emptyTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        let emptyBody = NSTextField(wrappingLabelWithString: "Colle une URL de vidéo, de musique ou de page.\nLes sites non reconnus se traitent dans l'extraction guidée.")
        emptyBody.alignment = .center
        emptyBody.textColor = .secondaryLabelColor
        emptyBody.font = .systemFont(ofSize: 12)
        let emptyButtons = NSStackView(views: [
            ClosureButton(title: "Extraction guidée") { GuidedBrowserController.shared.show() },
            ClosureButton(title: "Ouvrir le dossier") { DownloadStore.shared.openDownloadFolder() }
        ])
        emptyButtons.orientation = .horizontal
        emptyButtons.spacing = 10
        emptyStack.setViews([emptyIcon, emptyTitle, emptyBody, emptyButtons], in: .center)
        emptyStack.identifier = NSUserInterfaceItemIdentifier("empty")

        let body = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(scroll)
        body.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: body.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: body.centerYAnchor)
        ])
        emptyStack.isHidden = true

        // Footer
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        let clearButton = ClosureButton(symbol: "xmark.circle",
                                        tooltip: "Vider la file des éléments terminés, échoués ou annulés (l'historique est conservé)") { [weak self] in
            self?.store.clearFinished()
        }
        clearButton.controlSize = .small
        clearButton.contentTintColor = .secondaryLabelColor
        let historyButton = ClosureButton(symbol: "arrow.clockwise.circle",
                                          tooltip: "Historique des téléchargements") { [weak self] in
            self?.openHistory()
        }
        historyButton.controlSize = .small
        historyButton.contentTintColor = .secondaryLabelColor
        self.clearFinishedButton = clearButton
        self.historyButton = historyButton
        let footer = NSStackView(views: [countLabel, makeSpacer(), clearButton, historyButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 6
        footer.edgeInsets = NSEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)

        let root = NSStackView(views: [header, body, footer])
        root.orientation = .vertical
        root.spacing = 0
        root.distribution = .fill
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
        header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        body.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        body.heightAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true

        container.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        window?.contentView = container
        self.emptyStateView = emptyStack
        self.scrollView = scroll
    }

    private var emptyStateView: NSView?
    private var scrollView: NSScrollView?

    // MARK: Refresh

    private func refresh() {
        bannerLabel.stringValue = store.banner ?? ""
        bannerLabel.isHidden = (store.banner ?? "").isEmpty
        warningRow.isHidden = store.ytdlpPath != nil

        let active = store.activeJobs
        activityLabel.stringValue = active > 0 ? "\(active) actif(s)" : ""
        countLabel.stringValue = "\(store.jobs.count) élément(s)"

        let isEmpty = store.jobs.isEmpty
        emptyStateView?.isHidden = !isEmpty
        scrollView?.isHidden = isEmpty

        if tableView.numberOfRows != store.jobs.count {
            tableView.reloadData()
        } else {
            for row in 0..<store.jobs.count {
                if let view = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? JobRowView {
                    view.update(job: store.jobs[row])
                }
            }
        }
    }

    // MARK: Actions

    @objc private func addFromField() {
        let text = urlField.stringValue
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        urlField.stringValue = ""
        enqueueAndToast(text)
        window?.makeFirstResponder(urlField)
    }

    /// Adds a link and instantly shows that the download has been launched.
    func enqueueAndToast(_ text: String) {
        guard let id = store.enqueue(url: text),
              let job = store.jobs.first(where: { $0.id == id }) else { return }
        let detail = job.host.isEmpty ? job.displayTitle : job.host
        LaunchToast.showDownloadStarted(in: window, detail: detail)
    }

    private func pasteAndAdd() {
        if let value = NSPasteboard.general.string(forType: .string) {
            urlField.stringValue = value
            addFromField()
        }
    }

    @objc private func openGuided() {
        GuidedBrowserController.shared.show()
    }

    @objc private func openFolder() {
        store.openDownloadFolder()
    }

    @objc private func openSettings() {
        (NSApp.delegate as? AppDelegate)?.openSettings()
    }

    func openHistory() {
        HistoryWindowController.shared.show()
    }

    func focusURLField() {
        window?.makeFirstResponder(urlField)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        store.jobs.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < store.jobs.count else { return nil }
        let view = JobRowView()
        view.onLaunch = { [weak self] name in
            LaunchToast.showDownloadStarted(in: self?.window, detail: name)
        }
        view.update(job: store.jobs[row])
        return view
    }

    // MARK: - Smoke helpers

    func debugClickHistory() {
        if let historyButton {
            historyButton.performClick(nil)
        } else {
            openHistory()
        }
    }

    func debugClickClearFinished() {
        clearFinishedButton?.performClick(nil)
    }

    func debugFooterSymbols() -> [String] {
        [(clearFinishedButton as? ClosureButton)?.symbolName ?? "",
         (historyButton as? ClosureButton)?.symbolName ?? ""]
    }
}

private extension NSToolbarItem.Identifier {
    static let guidedBrowser = NSToolbarItem.Identifier("takeit.guided")
    static let downloadFolder = NSToolbarItem.Identifier("takeit.folder")
    static let settings = NSToolbarItem.Identifier("takeit.settings")
}

// MARK: - Job row

final class JobRowView: NSView {
    private let store = DownloadStore.shared
    private var jobID: UUID?
    private var renderedJobID: UUID?
    private var renderedStatus: JobStatus?

    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let bytesLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let spinner = NSProgressIndicator()
    private let thumb = NSImageView()
    private let actions = NSStackView()
    private let qualityRow = NSStackView()
    private let qualityPopup = NSPopUpButton()
    private let startButton = ClosureButton(title: "Démarrer") {}
    /// Tells the window to confirm that this job has just been launched.
    var onLaunch: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9

        // Thumbnail
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 7
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        thumb.widthAnchor.constraint(equalToConstant: 96).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 56).isActive = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        titleLabel.cell?.wraps = true

        metaLabel.font = .systemFont(ofSize: 11)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        bytesLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        bytesLabel.textColor = .tertiaryLabelColor

        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .systemRed
        errorLabel.maximumNumberOfLines = 2
        errorLabel.isHidden = true

        progress.style = .bar
        progress.controlSize = .small
        progress.minValue = 0
        progress.maxValue = 1
        progress.isHidden = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true

        qualityPopup.addItems(withTitles: ["Meilleure"])
        qualityPopup.controlSize = .small
        qualityPopup.target = self
        qualityPopup.action = #selector(qualityChanged)
        startButton.controlSize = .small
        startButton.font = .systemFont(ofSize: 11)
        startButton.onClick = { [weak self] in
            guard let self, let id = self.jobID else { return }
            self.store.start(id: id)
            self.onLaunch?(self.titleLabel.stringValue)
        }
        let qualityLabel = NSTextField(labelWithString: "Qualité")
        qualityLabel.font = .systemFont(ofSize: 11)
        qualityRow.setViews([qualityLabel, qualityPopup, startButton], in: .leading)
        qualityRow.orientation = .horizontal
        qualityRow.spacing = 6
        qualityRow.alignment = .centerY
        qualityRow.isHidden = true

        let progressLine = NSStackView(views: [progress, bytesLabel])
        progressLine.orientation = .horizontal
        progressLine.spacing = 8
        progressLine.alignment = .centerY
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let text = NSStackView(views: [titleLabel, metaLabel, progressLine, qualityRow, errorLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 4

        actions.orientation = .horizontal
        actions.spacing = 2
        actions.alignment = .top
        actions.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        let row = NSStackView(views: [thumb, text, makeSpacer(), actions])
        row.orientation = .horizontal
        row.spacing = 12
        row.alignment = .top
        row.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)

        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            progress.widthAnchor.constraint(greaterThanOrEqualToConstant: 150)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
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
            }
        } else {
            thumb.image = NSImage(systemSymbolName: job.audioOnly ? "music.note" : "film",
                                  accessibilityDescription: nil)
            thumb.contentTintColor = .tertiaryLabelColor
        }

        // Progress
        switch job.status {
        case .probing:
            progress.isHidden = true
            bytesLabel.stringValue = ""
            spinner.isHidden = false
            spinner.startAnimation(nil)
        case .downloading, .processing:
            spinner.isHidden = true
            spinner.stopAnimation(nil)
            progress.isHidden = false
            progress.isIndeterminate = job.progress <= 0
            if job.progress > 0 {
                progress.doubleValue = job.progress
            } else if !progress.isIndeterminate {
                progress.doubleValue = 0
            }
            if progress.isIndeterminate { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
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
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
    }

    private func buildActions(for job: MediaJob) {
        for view in actions.arrangedSubviews {
            actions.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        switch job.status {
        case .downloading, .probing, .processing:
            actions.addArrangedSubview(ClosureButton(symbol: "xmark.circle", tooltip: "Annuler") { [weak self] in
                self?.store.cancel(id: job.id)
            })
        case .finished:
            actions.addArrangedSubview(ClosureButton(symbol: "magnifyingglass", tooltip: "Afficher dans le Finder") { [weak self] in
                self?.store.reveal(id: job.id)
            })
        case .failed, .cancelled:
            actions.addArrangedSubview(ClosureButton(symbol: "safari", tooltip: "Ouvrir dans l'extraction guidée") {
                GuidedBrowserController.shared.show(initialURL: job.pageURL ?? job.url)
            })
            actions.addArrangedSubview(ClosureButton(symbol: "arrow.clockwise", tooltip: "Réessayer") { [weak self] in
                guard let self else { return }
                self.store.retry(id: job.id)
                self.onLaunch?(self.titleLabel.stringValue)
            })
        case .queued:
            actions.addArrangedSubview(ClosureButton(symbol: "play.circle", tooltip: "Démarrer") { [weak self] in
                guard let self else { return }
                self.store.start(id: job.id)
                self.onLaunch?(self.titleLabel.stringValue)
            })
        case .needsQuality:
            break
        }

        actions.addArrangedSubview(ClosureButton(symbol: "trash", tooltip: "Retirer de la file") { [weak self] in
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
