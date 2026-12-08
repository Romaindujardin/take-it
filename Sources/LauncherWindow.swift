import AppKit

// MARK: - Launcher palette

/// The identity colours of the launcher. They are deliberately literal rather
/// than dynamic: the main window is the one light, branded surface of the app.
enum LauncherPalette {
    static let coral = NSColor(srgbRed: 0.886, green: 0.400, blue: 0.290, alpha: 1)
    static let ink = NSColor(srgbRed: 0.090, green: 0.149, blue: 0.173, alpha: 1)
    static let muted = NSColor(srgbRed: 0.369, green: 0.431, blue: 0.443, alpha: 1)
    static let cream = NSColor(srgbRed: 0.969, green: 0.953, blue: 0.922, alpha: 1)
    static let soft = NSColor(srgbRed: 0.541, green: 0.584, blue: 0.584, alpha: 1)
    static let card = NSColor(srgbRed: 1, green: 0.996, blue: 0.986, alpha: 1)
    static let thumb = NSColor(srgbRed: 0.933, green: 0.914, blue: 0.875, alpha: 1)
    static let track = NSColor(srgbRed: 0.953, green: 0.902, blue: 0.875, alpha: 1)
}

// MARK: - Pieces

private final class LauncherBarView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = NSColor(srgbRed: 1, green: 0.988, blue: 0.965, alpha: 0.68).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.12
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -3)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }
}

private final class LauncherEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class LauncherTintView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private func styleLauncherBarButton(_ button: ClosureButton,
                                   iconSize: CGFloat = 14) {
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.contentTintColor = LauncherPalette.coral
    if let symbol = button.symbolName,
       let image = NSImage(systemSymbolName: symbol, accessibilityDescription: button.toolTip) {
        button.image = image.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: iconSize, weight: .medium))
    }
    button.setAccessibilityLabel(button.toolTip ?? "")
}

private func constrainLauncherButton(_ button: NSView, size: CGFloat = 22) {
    button.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        button.widthAnchor.constraint(equalToConstant: size),
        button.heightAnchor.constraint(equalToConstant: size)
    ])
}

// MARK: - Add link panel

private final class AddLinkRootView: NSView {
    override var isFlipped: Bool { true }
}

private final class AddLinkViewController: NSViewController {
    let field = NSTextField()
    var onSubmit: ((String) -> Void)?

    override func loadView() {
        let root = AddLinkRootView(frame: NSRect(x: 0, y: 0, width: 380, height: 142))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(srgbRed: 0.984,
                                              green: 0.973,
                                              blue: 0.949,
                                              alpha: 1).cgColor

        let title = NSTextField(labelWithString: "Nouveau téléchargement")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = LauncherPalette.ink
        title.frame = NSRect(x: 18, y: 14, width: 344, height: 18)

        let hint = NSTextField(labelWithString: "Vidéo, audio, HLS ou page web.")
        hint.font = .systemFont(ofSize: 10.5)
        hint.textColor = LauncherPalette.muted
        hint.frame = NSRect(x: 18, y: 34, width: 344, height: 15)

        field.placeholderString = "https://…"
        field.font = .systemFont(ofSize: 12)
        field.bezelStyle = .roundedBezel
        field.target = self
        field.action = #selector(submit)
        field.frame = NSRect(x: 18, y: 56, width: 344, height: 28)
        field.setAccessibilityLabel("Adresse du média à télécharger")

        let paste = NSButton(title: "Coller", target: self, action: #selector(paste))
        paste.isBordered = false
        paste.wantsLayer = true
        paste.layer?.backgroundColor = LauncherPalette.card.cgColor
        paste.layer?.cornerRadius = 7
        paste.attributedTitle = NSAttributedString(
            string: "Coller",
            attributes: [.foregroundColor: LauncherPalette.ink,
                         .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        paste.frame = NSRect(x: 18, y: 96, width: 86, height: 28)

        let download = NSButton(title: "Télécharger", target: self, action: #selector(submit))
        download.isBordered = false
        download.wantsLayer = true
        download.layer?.backgroundColor = LauncherPalette.coral.cgColor
        download.layer?.cornerRadius = 7
        download.attributedTitle = NSAttributedString(
            string: "Télécharger",
            attributes: [.foregroundColor: LauncherPalette.cream,
                         .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        download.frame = NSRect(x: 276, y: 96, width: 86, height: 28)

        for view in [title, hint, field, paste, download] {
            root.addSubview(view)
        }
        view = root
    }

    func prepare(prefill: String?) {
        if let prefill { field.stringValue = prefill }
    }

    func focus() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.view.window?.makeFirstResponder(self.field)
        }
    }

    @objc private func paste() {
        if let value = NSPasteboard.general.string(forType: .string) {
            field.stringValue = value
        }
        focus()
    }

    @objc private func submit() {
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            NSSound.beep()
            focus()
            return
        }
        onSubmit?(text)
    }
}

// MARK: - Main window

final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let store = DownloadStore.shared
    private let tableView = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "Aucun téléchargement")
    private let listTitle = NSTextField(labelWithString: "Téléchargements")
    private let listCount = NSTextField(labelWithString: "")
    private let bannerLabel = NSTextField(labelWithString: "")
    private let warningRow = NSStackView()
    private let addController = AddLinkViewController()
    private var addPopover: NSPopover?
    private var addButton: ClosureButton?
    private var historyButton: ClosureButton?
    private var clearFinishedButton: ClosureButton?
    private var emptyLogo: NSImageView?
    private var barView: NSView?
    private var listContainer: NSView?
    private var noticeStack: NSStackView?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable,
                                          .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.title = "Take It"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.minSize = NSSize(width: 880, height: 560)
        window.appearance = NSAppearance(named: .aqua)
        window.setFrameAutosaveName("TakeItMainWindow")
        super.init(window: window)
        buildContent()
        window.center()
        store.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Content

    private func buildContent() {
        let root = DropContainerView()
        root.wantsLayer = true
        root.onDropText = { [weak self] text in self?.enqueueAndToast(text) }

        let effect = LauncherEffectView()
        // .sidebar is one of the light materials that genuinely lets the
        // desktop through; .underWindowBackground painted an opaque veil.
        effect.material = .sidebar
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(effect)

        let tint = LauncherTintView()
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(srgbRed: 0.969,
                                              green: 0.949,
                                              blue: 0.910,
                                              alpha: 0.05).cgColor
        tint.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(tint)

        // The picture that replaces the empty queue, exactly like the mockup.
        let logo = NSImageView()
        logo.imageScaling = .scaleProportionallyUpOrDown
        logo.imageAlignment = .alignCenter
        if let url = Bundle.main.url(forResource: "LauncherGlyph", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            logo.image = image
        } else {
            logo.image = NSImage(systemSymbolName: "arrow.down.circle",
                                 accessibilityDescription: "Take It")
            logo.contentTintColor = LauncherPalette.muted
        }
        logo.setAccessibilityLabel("Take It")
        logo.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(logo)
        emptyLogo = logo

        let bar = buildBar()
        barView = bar

        let list = buildList()
        root.addSubview(list)
        listContainer = list

        let notice = buildNotice()
        root.addSubview(notice)
        noticeStack = notice

        let wordmark = makeWordmark()
        root.addSubview(wordmark)

        // Add the floating bar last so the queue and its scroll view always
        // stay behind it, even if a future layout change brings them closer.
        root.addSubview(bar)

        let listTop = list.topAnchor.constraint(equalTo: notice.bottomAnchor, constant: 12)
        listTop.priority = .defaultHigh

        NSLayoutConstraint.activate([
            effect.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            effect.topAnchor.constraint(equalTo: root.topAnchor),
            effect.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            tint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor),
            tint.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            wordmark.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 88),
            // Centre the 17 pt wordmark on the native traffic lights
            // (14x14 at y=9, so 9-23 and centre 16).
            wordmark.centerYAnchor.constraint(equalTo: root.topAnchor, constant: 16),
            logo.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -6),
            logo.widthAnchor.constraint(equalToConstant: 128),
            logo.heightAnchor.constraint(equalToConstant: 160),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            bar.heightAnchor.constraint(equalToConstant: 24),
            list.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            list.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),
            list.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: 84),
            list.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -12),
            notice.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            notice.topAnchor.constraint(equalTo: root.topAnchor, constant: 36),
            notice.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24),
            listTop
        ])

        window?.contentView = root
    }

    private func buildBar() -> NSView {
        let bar = LauncherBarView()
        bar.translatesAutoresizingMaskIntoConstraints = false

        let add = ClosureButton(symbol: "plus",
                                tooltip: "Ajouter un lien (⌘N)",
                                onClick: { [weak self] in self?.focusURLField() })
        styleLauncherBarButton(add)
        constrainLauncherButton(add, size: 22)
        addButton = add

        let browser = ClosureButton(symbol: "globe",
                                    tooltip: "Extraction guidée (⌘⇧B)",
                                    onClick: { GuidedBrowserController.shared.show() })
        styleLauncherBarButton(browser)
        constrainLauncherButton(browser)

        let history = ClosureButton(symbol: "arrow.clockwise",
                                    tooltip: "Historique",
                                    onClick: { [weak self] in self?.openHistory() })
        styleLauncherBarButton(history)
        constrainLauncherButton(history)
        historyButton = history

        let clearQueue = ClosureButton(symbol: "xmark",
                                       tooltip: "Tout supprimer de la file",
                                       onClick: { [weak self] in self?.confirmClearQueue() })
        styleLauncherBarButton(clearQueue)
        constrainLauncherButton(clearQueue)

        let settings = ClosureButton(symbol: "gearshape",
                                     tooltip: "Réglages (⌘,)",
                                     onClick: { [weak self] in self?.openSettings() })
        styleLauncherBarButton(settings)
        constrainLauncherButton(settings)

        let left = NSStackView(views: [add, browser])
        left.orientation = .horizontal
        left.alignment = .centerY
        left.spacing = 5
        left.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(left)

        let right = NSStackView(views: [history, clearQueue, settings])
        right.orientation = .horizontal
        right.alignment = .centerY
        right.spacing = 5
        right.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(right)

        statusLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        statusLabel.textColor = LauncherPalette.ink
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(statusLabel)

        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 11),
            left.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -11),
            right.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            statusLabel.centerXAnchor.constraint(equalTo: bar.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -8)
        ])

        return bar
    }

    private func buildList() -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        listTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        listTitle.textColor = LauncherPalette.ink
        listCount.font = .systemFont(ofSize: 10.5)
        listCount.textColor = LauncherPalette.muted

        let clear = ClosureButton(symbol: "xmark.circle",
                                  tooltip: "Effacer les éléments terminés, échoués ou annulés",
                                  onClick: { [weak self] in self?.store.clearFinished() })
        clear.contentTintColor = LauncherPalette.muted
        clear.image = clear.image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        constrainLauncherButton(clear, size: 22)
        clearFinishedButton = clear

        let folder = ClosureButton(symbol: "folder",
                                   tooltip: "Ouvrir le dossier de téléchargement",
                                   onClick: { [weak self] in self?.openFolder() })
        folder.contentTintColor = LauncherPalette.muted
        folder.image = folder.image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        constrainLauncherButton(folder, size: 22)

        let header = NSStackView(views: [listTitle, listCount, makeSpacer(), clear, folder])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 6
        header.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(header)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("job"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 72
        tableView.usesAutomaticRowHeights = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.backgroundColor = .clear
        tableView.selectionHighlightStyle = .none
        tableView.intercellSpacing = NSSize(width: 0, height: 6)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scroll)

        NSLayoutConstraint.activate([
            // The table insets its row views by 16 pt; align the header with
            // the white cards rather than with the scroll view itself.
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.heightAnchor.constraint(equalToConstant: 22),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    private func buildNotice() -> NSStackView {
        bannerLabel.font = .systemFont(ofSize: 11)
        bannerLabel.textColor = .systemRed
        bannerLabel.lineBreakMode = .byTruncatingTail
        bannerLabel.maximumNumberOfLines = 2
        bannerLabel.isHidden = true

        let warningIcon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                                     accessibilityDescription: nil) ?? NSImage())
        warningIcon.contentTintColor = .systemOrange
        let warningText = NSTextField(labelWithString: "yt-dlp est absent : seuls les fichiers directs et les flux HLS/DASH seront téléchargeables.")
        warningText.font = .systemFont(ofSize: 11)
        warningText.textColor = LauncherPalette.muted
        warningText.lineBreakMode = .byTruncatingTail
        warningText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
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

        let notice = NSStackView(views: [bannerLabel, warningRow])
        notice.orientation = .vertical
        notice.alignment = .leading
        notice.spacing = 6
        notice.isHidden = true
        notice.translatesAutoresizingMaskIntoConstraints = false
        return notice
    }

    private func makeWordmark() -> NSView {
        let take = NSTextField(labelWithString: "take")
        take.font = .systemFont(ofSize: 14, weight: .bold)
        take.textColor = LauncherPalette.ink
        take.setContentHuggingPriority(.required, for: .horizontal)

        let play = NSImageView()
        play.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 7, weight: .bold))
        play.contentTintColor = LauncherPalette.coral
        play.setContentHuggingPriority(.required, for: .horizontal)
        play.widthAnchor.constraint(equalToConstant: 7).isActive = true
        play.heightAnchor.constraint(equalToConstant: 9).isActive = true

        let it = NSTextField(labelWithString: "it")
        it.font = .systemFont(ofSize: 14, weight: .bold)
        it.textColor = LauncherPalette.ink
        it.setContentHuggingPriority(.required, for: .horizontal)

        let stack = NSStackView(views: [take, play, it])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3
        stack.setAccessibilityLabel("Take It")
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    // MARK: Refresh

    private func refresh() {
        bannerLabel.stringValue = store.banner ?? ""
        bannerLabel.isHidden = (store.banner ?? "").isEmpty
        warningRow.isHidden = store.ytdlpPath != nil
        noticeStack?.isHidden = bannerLabel.isHidden && warningRow.isHidden

        let jobs = store.jobs
        let isEmpty = jobs.isEmpty
        emptyLogo?.isHidden = !isEmpty
        listContainer?.isHidden = isEmpty

        if isEmpty {
            statusLabel.stringValue = "Aucun téléchargement"
        } else {
            let active = store.activeJobs
            let noun = jobs.count > 1 ? "éléments" : "élément"
            statusLabel.stringValue = active > 0
                ? "\(jobs.count) \(noun) · \(active) actif\(active > 1 ? "s" : "")"
                : "\(jobs.count) \(noun)"
        }

        listCount.stringValue = jobs.isEmpty
            ? ""
            : "\(jobs.count) \(jobs.count > 1 ? "éléments" : "élément")"

        if tableView.numberOfRows != jobs.count {
            tableView.reloadData()
        } else {
            for row in 0..<jobs.count {
                if let view = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? JobRowView {
                    view.update(job: jobs[row])
                }
            }
        }

    }

    // MARK: Actions

    /// Adds a link and instantly shows that the download has been launched.
    func enqueueAndToast(_ text: String) {
        guard let id = store.enqueue(url: text),
              let job = store.jobs.first(where: { $0.id == id }) else { return }
        let detail = job.host.isEmpty ? job.displayTitle : job.host
        LaunchToast.showDownloadStarted(in: window, detail: detail)
    }

    func focusURLField() {
        showAddPanel(prefill: nil)
    }

    private func confirmClearQueue() {
        guard !store.jobs.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Supprimer tous les téléchargements ?"
        alert.informativeText = "La file sera vidée. Les fichiers déjà téléchargés et l'historique sont conservés."
        alert.addButton(withTitle: "Tout supprimer")
        alert.addButton(withTitle: "Annuler")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.store.clearAll()
        }
    }

    private func showAddPanel(prefill: String?) {
        if addPopover == nil {
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = true
            popover.appearance = NSAppearance(named: .aqua)
            popover.contentSize = NSSize(width: 380, height: 142)
            popover.contentViewController = addController
            addController.onSubmit = { [weak self] text in
                self?.submitLink(text)
            }
            addPopover = popover
        }
        addController.prepare(prefill: prefill)
        guard let button = addButton, let popover = addPopover else { return }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds,
                         of: button,
                         preferredEdge: .maxY)
        }
        addController.focus()
    }

    private func submitLink(_ text: String) {
        addPopover?.performClose(nil)
        addController.field.stringValue = ""
        enqueueAndToast(text)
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

    /// High-resolution captures used to inspect the bar and add panel without
    /// taking a screenshot of the whole desktop.
    func debugCaptureBar(to path: String) -> Bool {
        guard let bar = barView, let window else { return false }
        // The narrowest supported window is the useful stress case for the bar.
        window.setContentSize(NSSize(width: 880, height: 560))
        window.contentView?.layoutSubtreeIfNeeded()
        return debugWriteImage(of: bar, to: path)
    }

    func debugCaptureAddPanel(to path: String) -> Bool {
        showAddPanel(prefill: "https://exemple.com/video")
        let view = addController.view
        return debugWriteImage(of: view, to: path)
    }

    private func debugWriteImage(of view: NSView, to path: String, scale: CGFloat = 4) -> Bool {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return false }
        view.cacheDisplay(in: bounds, to: rep)

        let image = NSImage(size: NSSize(width: bounds.width * scale,
                                         height: bounds.height * scale))
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        rep.draw(in: NSRect(x: 0, y: 0,
                            width: bounds.width * scale,
                            height: bounds.height * scale))
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            return true
        } catch {
            return false
        }
    }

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
        [clearFinishedButton?.symbolName ?? "",
         historyButton?.symbolName ?? ""]
    }
}
