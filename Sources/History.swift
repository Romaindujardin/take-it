import AppKit

/// A separate window for finished downloads. History survives clearing the
/// queue and is pruned only by the retention setting in Preferences.
final class HistoryWindowController: NSWindowController, NSWindowDelegate,
                                     NSTableViewDataSource, NSTableViewDelegate {
    static let shared = HistoryWindowController()

    private let store = DownloadStore.shared
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let countLabel = NSTextField(labelWithString: "")
    private let retentionLabel = NSTextField(labelWithString: "")
    private let emptyView = NSStackView()
    private let clearButton = ClosureButton(symbol: "trash", tooltip: "Effacer l'historique") {}

    private var entries: [MediaJob] = []
    private var refreshWork: DispatchWorkItem?
    private var observing = false
    private var retentionTimer: Timer?

    private init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Historique"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = LauncherPalette.cream
        window.appearance = NSAppearance(named: .aqua)
        window.minSize = NSSize(width: 680, height: 420)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.setFrameAutosaveName("TakeItHistoryWindow")
        clearButton.onClick = { [weak self] in self?.confirmClear() }
        buildContent()
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Presentation

    func show() {
        if !observing {
            observing = true
            store.onHistoryChange = { [weak self] in self?.scheduleRefresh() }
        }
        // Opening the window is also a chance to apply an elapsed retention.
        store.pruneHistory()
        refresh()
        if retentionTimer == nil {
            let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
                self?.store.pruneHistory()
            }
            RunLoop.main.add(timer, forMode: .common)
            retentionTimer = timer
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        retentionTimer?.invalidate()
        retentionTimer = nil
        if observing {
            observing = false
            store.onHistoryChange = nil
        }
    }

    // MARK: - Layout

    private func buildContent() {
        let title = NSTextField(labelWithString: "Historique")
        title.font = .systemFont(ofSize: 21, weight: .bold)
        let subtitle = NSTextField(labelWithString: "Les téléchargements terminés restent ici, même après avoir vidé la file.")
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 1

        let header = NSStackView(views: [titles, makeSpacer()])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 12, right: 18)

        // Table
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("history"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 76
        table.intercellSpacing = NSSize(width: 0, height: 7)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(redownloadSelected)

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder

        // Empty state
        let emptyIcon = NSImageView(image: NSImage(systemSymbolName: "arrow.clockwise.circle",
                                                   accessibilityDescription: nil) ?? NSImage())
        emptyIcon.contentTintColor = .tertiaryLabelColor
        emptyIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 38, weight: .regular)
        let emptyTitle = NSTextField(labelWithString: "Aucun téléchargement terminé")
        emptyTitle.font = .systemFont(ofSize: 15, weight: .semibold)
        let emptyBody = NSTextField(wrappingLabelWithString: "Les fichiers terminés apparaissent ici.\nTu pourras les relancer, les retrouver dans le Finder ou les retirer de l'historique.")
        emptyBody.alignment = .center
        emptyBody.textColor = .secondaryLabelColor
        emptyBody.font = .systemFont(ofSize: 12)
        emptyBody.widthAnchor.constraint(equalToConstant: 380).isActive = true
        let settingsButton = ClosureButton(title: "Réglages de conservation") {
            (NSApp.delegate as? AppDelegate)?.openSettings()
        }
        settingsButton.controlSize = .small
        emptyView.setViews([emptyIcon, emptyTitle, emptyBody, settingsButton], in: .center)
        emptyView.orientation = .vertical
        emptyView.alignment = .centerX
        emptyView.spacing = 9

        let body = NSView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(scroll)
        body.addSubview(emptyView)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: body.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            emptyView.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            emptyView.centerYAnchor.constraint(equalTo: body.centerYAnchor)
        ])

        // Footer
        retentionLabel.font = .systemFont(ofSize: 11)
        retentionLabel.textColor = .secondaryLabelColor
        retentionLabel.lineBreakMode = .byTruncatingTail
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        clearButton.controlSize = .small
        clearButton.contentTintColor = .secondaryLabelColor

        let footer = NSStackView(views: [retentionLabel, makeSpacer(), countLabel, clearButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 8
        footer.edgeInsets = NSEdgeInsets(top: 8, left: 18, bottom: 8, right: 18)

        let root = NSStackView(views: [header, body, footer])
        root.orientation = .vertical
        root.spacing = 0
        root.distribution = .fill
        body.setContentHuggingPriority(.defaultLow, for: .vertical)
        body.heightAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true

        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = LauncherPalette.cream.cgColor
        container.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            root.topAnchor.constraint(equalTo: container.topAnchor),
            root.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            header.widthAnchor.constraint(equalTo: root.widthAnchor),
            footer.widthAnchor.constraint(equalTo: root.widthAnchor),
            body.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
        window?.contentView = container
    }

    // MARK: - Refresh

    private func scheduleRefresh() {
        refreshWork?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    private func refresh() {
        entries = store.history
        table.reloadData()
        countLabel.stringValue = entries.count == 1 ? "1 élément" : "\(entries.count) éléments"
        retentionLabel.stringValue = HistoryPolicy.detail(for: store.settings.historyRetentionDays)
        retentionLabel.toolTip = retentionLabel.stringValue

        let empty = entries.isEmpty
        emptyView.isHidden = !empty
        scroll.isHidden = empty
        clearButton.isHidden = empty
    }

    // MARK: - Actions

    @objc private func redownloadSelected() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < entries.count else { return }
        redownload(entries[row])
    }

    private func redownload(_ entry: MediaJob) {
        guard store.redownloadHistory(id: entry.id) != nil else {
            let hasPage = !(entry.pageURL ?? "").isEmpty
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Impossible de relancer ce téléchargement"
            alert.informativeText = store.banner ?? "Le lien d'origine n'est plus valide."
            alert.addButton(withTitle: "OK")
            if hasPage { alert.addButton(withTitle: "Ouvrir la page d'origine") }
            if alert.runModal() == .alertSecondButtonReturn {
                openGuided(entry)
            }
            return
        }
        let detail = entry.host.isEmpty ? entry.displayTitle : entry.host
        LaunchToast.showDownloadStarted(in: window, detail: detail)
    }

    private func openGuided(_ entry: MediaJob) {
        guard let page = entry.pageURL, !page.isEmpty else { return }
        GuidedBrowserController.shared.show(initialURL: page)
    }

    private func reveal(_ entry: MediaJob) {
        if let path = entry.filePath, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            store.openDownloadFolder()
        }
    }

    private func confirmClear() {
        guard !entries.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Effacer l'historique ?"
        alert.informativeText = "Les entrées seront retirées de l'historique. Les fichiers déjà téléchargés resteront sur le disque."
        alert.addButton(withTitle: "Effacer l'historique")
        alert.addButton(withTitle: "Annuler")
        if alert.runModal() == .alertFirstButtonReturn {
            store.clearHistory()
        }
    }

    // MARK: - Table data

    func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < entries.count else { return nil }
        let entry = entries[row]
        let view = HistoryRowView()
        view.update(entry: entry)
        view.onRedownload = { [weak self] in self?.redownload(entry) }
        view.onGuided = { [weak self] in self?.openGuided(entry) }
        view.onReveal = { [weak self] in self?.reveal(entry) }
        view.onRemove = { [weak self] in self?.store.removeHistory(id: entry.id) }
        return view
    }

    // MARK: - Smoke helpers

    var debugIsVisible: Bool { window?.isVisible == true }
    var debugRowCount: Int { entries.count }
    var debugRetentionText: String { retentionLabel.stringValue }
    var debugFirstID: UUID? { entries.first?.id }

    /// Clicks the real row button, so the smoke covers layout and hit targets.
    @discardableResult
    func debugClickFirstRowButton(tooltip: String) -> Bool {
        guard let button = Self.findButton(in: firstRowView(), tooltip: tooltip) else { return false }
        button.performClick(nil)
        return true
    }

    func debugHasFirstRowButton(tooltip: String) -> Bool {
        Self.findButton(in: firstRowView(), tooltip: tooltip) != nil
    }

    private func firstRowView() -> NSView? {
        table.view(atColumn: 0, row: 0, makeIfNecessary: true)
    }

    private static func findButton(in view: NSView?, tooltip: String) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton, button.toolTip == tooltip { return button }
        for subview in view.subviews {
            if let found = findButton(in: subview, tooltip: tooltip) { return found }
        }
        return nil
    }

}

// MARK: - Row

private final class HistoryRowView: NSView {
    var onRedownload: (() -> Void)?
    var onGuided: (() -> Void)?
    var onReveal: (() -> Void)?
    var onRemove: (() -> Void)?

    private let thumb = NSImageView()
    private let guidedButton: ClosureButton
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private var representedID: UUID?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init() {
        guidedButton = ClosureButton(symbol: "globe",
                                     tooltip: "Ouvrir la page d'origine dans l'extraction guidée") {}
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        thumb.widthAnchor.constraint(equalToConstant: 86).isActive = true
        thumb.heightAnchor.constraint(equalToConstant: 50).isActive = true

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1

        metaLabel.font = .systemFont(ofSize: 11)
        metaLabel.textColor = .secondaryLabelColor
        metaLabel.lineBreakMode = .byTruncatingTail

        pathLabel.font = .systemFont(ofSize: 10)
        pathLabel.textColor = .tertiaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle

        let text = NSStackView(views: [titleLabel, metaLabel, pathLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2

        let redownload = ClosureButton(symbol: "arrow.down.circle", tooltip: "Relancer ce téléchargement") { [weak self] in
            self?.onRedownload?()
        }
        guidedButton.onClick = { [weak self] in self?.onGuided?() }
        let reveal = ClosureButton(symbol: "folder", tooltip: "Afficher le fichier dans le Finder") { [weak self] in
            self?.onReveal?()
        }
        let remove = ClosureButton(symbol: "trash", tooltip: "Retirer de l'historique (le fichier est conservé)") { [weak self] in
            self?.onRemove?()
        }
        let actions = NSStackView(views: [redownload, guidedButton, reveal, remove])
        actions.orientation = .horizontal
        actions.spacing = 2
        actions.alignment = .centerY
        for button in [redownload, guidedButton, reveal, remove] {
            button.controlSize = .small
            button.contentTintColor = .secondaryLabelColor
        }

        for view in [thumb, text, actions] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            thumb.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 11),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -8),
            actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            actions.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 64)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
    }

    func update(entry: MediaJob) {
        representedID = entry.id
        guidedButton.isHidden = (entry.pageURL ?? "").isEmpty
        titleLabel.stringValue = entry.displayTitle
        titleLabel.toolTip = entry.displayTitle
        setAccessibilityLabel("Téléchargement \(entry.displayTitle)")

        var parts: [String] = []
        if !entry.host.isEmpty { parts.append(entry.host) }
        let date = entry.finishedAt ?? entry.createdAt
        parts.append(Self.dateFormatter.string(from: date))
        let bytes = entry.bytesTotal > 0 ? entry.bytesTotal : Self.fileSize(entry.filePath)
        if bytes > 0 { parts.append(Format.bytes(bytes)) }
        metaLabel.stringValue = parts.joined(separator: " · ")

        if let path = entry.filePath, !path.isEmpty {
            pathLabel.stringValue = (path as NSString).abbreviatingWithTildeInPath
            pathLabel.toolTip = path
        } else {
            pathLabel.stringValue = "Fichier non disponible"
            pathLabel.toolTip = nil
        }

        if let raw = entry.thumbnail, let url = URL(string: raw) {
            setPlaceholder(for: entry)
            ThumbnailLoader.shared.load(url) { [weak self] image in
                guard let self, self.representedID == entry.id else { return }
                if let image {
                    self.thumb.image = image
                    self.thumb.contentTintColor = nil
                }
            }
        } else {
            setPlaceholder(for: entry)
        }
    }

    private func setPlaceholder(for entry: MediaJob) {
        thumb.contentTintColor = .tertiaryLabelColor
        thumb.image = NSImage(systemSymbolName: entry.audioOnly ? "music.note" : "film",
                              accessibilityDescription: nil)
    }

    private static func fileSize(_ path: String?) -> Int64 {
        guard let path,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}
