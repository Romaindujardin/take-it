import AppKit

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class SettingsWindowController: NSWindowController, NSTextViewDelegate {
    private let store = DownloadStore.shared

    private let directoryField = SettingsWindowController.makeField()
    private let proxyField = SettingsWindowController.makeField()
    private let userAgentField = SettingsWindowController.makeField()
    private let fileNameField = SettingsWindowController.makeField()
    private let ytdlpField = SettingsWindowController.makeField()
    private let ffmpegField = SettingsWindowController.makeField()

    private let qualityPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let historyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let historyNote = NSTextField(wrappingLabelWithString: "")
    private let audioFormatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let cookiesPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let askSwitch = NSSwitch()
    private let audioSwitch = NSSwitch()
    private let mp4Switch = NSSwitch()
    private let openSwitch = NSSwitch()
    private let insecureSwitch = NSSwitch()
    private let popupSwitch = NSSwitch()
    private let concurrentStepper = NSStepper()
    private let concurrentLabel = NSTextField(labelWithString: "")
    private let headersView = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 64))
    private let ytdlpStatus = NSTextField(labelWithString: "")
    private let ffmpegStatus = NSTextField(labelWithString: "")

    private let audioFormats = ["mp3", "m4a", "opus", "flac", "wav"]
    private let browsers = ["", "safari", "chrome", "chromium", "firefox", "edge", "brave", "opera", "vivaldi"]

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Réglages"
        window.titlebarAppearsTransparent = true
        window.backgroundColor = LauncherPalette.cream
        window.appearance = NSAppearance(named: .aqua)
        window.minSize = NSSize(width: 580, height: 520)
        super.init(window: window)
        buildContent()
        window.center()
        reload()
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func makeField() -> NSTextField {
        let field = NSTextField()
        field.bezelStyle = .roundedBezel
        field.font = .systemFont(ofSize: 12)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    // MARK: Layout

    private func buildContent() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder

        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)

        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18)
        ])

        // Téléchargements
        stack.addArrangedSubview(section("Téléchargements"))

        directoryField.target = self
        directoryField.action = #selector(fieldChanged(_:))
        let chooseButton = ClosureButton(title: "Choisir…") { [weak self] in self?.chooseDirectory() }
        chooseButton.controlSize = .small
        let openButton = ClosureButton(title: "Ouvrir") { DownloadStore.shared.openDownloadFolder() }
        openButton.controlSize = .small
        let directoryRow = NSStackView(views: [directoryField, chooseButton, openButton])
        directoryRow.orientation = .horizontal
        directoryRow.spacing = 6
        stack.addArrangedSubview(labeledRow("Dossier de destination", directoryRow, width: 180))

        qualityPopup.target = self
        qualityPopup.action = #selector(popupChanged(_:))
        qualityPopup.addItem(withTitle: "Meilleure disponible")
        qualityPopup.lastItem?.tag = 0
        for height in QualityPresets.heights {
            qualityPopup.addItem(withTitle: "\(height)p")
            qualityPopup.lastItem?.tag = height
        }
        qualityPopup.controlSize = .small
        stack.addArrangedSubview(labeledRow("Qualité maximale", qualityPopup, width: 180))

        askSwitch.target = self
        askSwitch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Demander la qualité si plusieurs choix", askSwitch, width: 260))

        audioSwitch.target = self
        audioSwitch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Télécharger uniquement l'audio", audioSwitch, width: 260))

        audioFormatPopup.target = self
        audioFormatPopup.action = #selector(popupChanged(_:))
        audioFormatPopup.addItems(withTitles: audioFormats.map { $0.uppercased() })
        audioFormatPopup.controlSize = .small
        stack.addArrangedSubview(labeledRow("Format audio", audioFormatPopup, width: 180))

        mp4Switch.target = self
        mp4Switch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Forcer le conteneur MP4", mp4Switch, width: 260))

        concurrentStepper.minValue = 1
        concurrentStepper.maxValue = 6
        concurrentStepper.increment = 1
        concurrentStepper.target = self
        concurrentStepper.action = #selector(stepperChanged(_:))
        concurrentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let concurrentRow = NSStackView(views: [concurrentStepper, concurrentLabel])
        concurrentRow.orientation = .horizontal
        concurrentRow.spacing = 8
        stack.addArrangedSubview(labeledRow("Téléchargements simultanés", concurrentRow, width: 180))

        openSwitch.target = self
        openSwitch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Ouvrir le fichier à la fin", openSwitch, width: 260))

        // Historique
        stack.addArrangedSubview(section("Historique"))
        historyPopup.target = self
        historyPopup.action = #selector(popupChanged(_:))
        historyPopup.addItems(withTitles: HistoryPolicy.options.map(HistoryPolicy.label))
        historyPopup.controlSize = .small
        stack.addArrangedSubview(labeledRow("Conserver l'historique", historyPopup, width: 180))
        historyNote.font = .systemFont(ofSize: 11)
        historyNote.textColor = .secondaryLabelColor
        historyNote.widthAnchor.constraint(equalToConstant: 540).isActive = true
        stack.addArrangedSubview(historyNote)

        // Réseau
        stack.addArrangedSubview(section("Réseau et réseaux restrictifs"))

        proxyField.target = self
        proxyField.action = #selector(fieldChanged(_:))
        proxyField.placeholderString = "http://hôte:port ou socks5://hôte:port"
        stack.addArrangedSubview(labeledRow("Proxy", proxyField, width: 180))

        userAgentField.target = self
        userAgentField.action = #selector(fieldChanged(_:))
        stack.addArrangedSubview(labeledRow("User-Agent", userAgentField, width: 180))

        let headersLabel = NSTextField(labelWithString: "En-têtes supplémentaires (un par ligne, « Nom: valeur »)")
        headersLabel.font = .systemFont(ofSize: 11)
        headersLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(headersLabel)

        headersView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        headersView.isRichText = false
        headersView.delegate = self
        headersView.autoresizingMask = [.width]
        let headersScroll = NSScrollView()
        headersScroll.documentView = headersView
        headersScroll.hasVerticalScroller = true
        headersScroll.borderType = .bezelBorder
        headersScroll.heightAnchor.constraint(equalToConstant: 64).isActive = true
        headersScroll.widthAnchor.constraint(equalToConstant: 420).isActive = true
        stack.addArrangedSubview(headersScroll)

        cookiesPopup.target = self
        cookiesPopup.action = #selector(popupChanged(_:))
        cookiesPopup.addItems(withTitles: browsers.map { $0.isEmpty ? "Aucun" : $0.capitalized })
        cookiesPopup.controlSize = .small
        stack.addArrangedSubview(labeledRow("Cookies du navigateur", cookiesPopup, width: 180))

        insecureSwitch.target = self
        insecureSwitch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Ignorer les erreurs de certificat TLS", insecureSwitch, width: 260))

        let networkNote = NSTextField(wrappingLabelWithString: "Le proxy, le User-Agent et les en-têtes s'appliquent aux téléchargements ; le navigateur guidé reprend le proxy (macOS 14+) et le User-Agent. Take It ne contourne pas les DRM : il sert à récupérer des médias accessibles avec ta session.")
        networkNote.font = .systemFont(ofSize: 11)
        networkNote.textColor = .secondaryLabelColor
        networkNote.widthAnchor.constraint(equalToConstant: 540).isActive = true
        stack.addArrangedSubview(networkNote)

        // Extraction guidée
        stack.addArrangedSubview(section("Extraction guidée"))
        popupSwitch.target = self
        popupSwitch.action = #selector(switchChanged(_:))
        stack.addArrangedSubview(labeledRow("Bloquer les fenêtres pop-up", popupSwitch, width: 260))
        let popupNote = NSTextField(wrappingLabelWithString: "Décoché, les pop-ups du navigateur guidé s'ouvrent dans une fenêtre Take It et leurs médias sont détectés dans la même liste. Coché, les pop-ups scriptés sont refusés et signalés dans la barre d'état ; un lien que tu cliques n'est jamais bloqué. Maximum \(PopupWindowController.maximum) fenêtres.")
        popupNote.font = .systemFont(ofSize: 11)
        popupNote.textColor = .secondaryLabelColor
        popupNote.widthAnchor.constraint(equalToConstant: 540).isActive = true
        stack.addArrangedSubview(popupNote)

        // Moteurs
        stack.addArrangedSubview(section("Moteurs"))

        ytdlpStatus.font = .systemFont(ofSize: 11)
        ffmpegStatus.font = .systemFont(ofSize: 11)
        stack.addArrangedSubview(labeledRow("yt-dlp", ytdlpStatus, width: 180))
        ytdlpField.target = self
        ytdlpField.action = #selector(fieldChanged(_:))
        ytdlpField.placeholderString = "Chemin personnalisé (facultatif)"
        stack.addArrangedSubview(labeledRow("Chemin yt-dlp", ytdlpField, width: 180))

        stack.addArrangedSubview(labeledRow("ffmpeg", ffmpegStatus, width: 180))
        ffmpegField.target = self
        ffmpegField.action = #selector(fieldChanged(_:))
        ffmpegField.placeholderString = "Chemin personnalisé (facultatif)"
        stack.addArrangedSubview(labeledRow("Chemin ffmpeg", ffmpegField, width: 180))

        let copyBrew = ClosureButton(title: "Copier « brew install yt-dlp »") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install yt-dlp", forType: .string)
        }
        copyBrew.controlSize = .small
        stack.addArrangedSubview(copyBrew)

        let toolNote = NSTextField(wrappingLabelWithString: "Pour les sites qui exigent une session, connecte-toi dans le navigateur de l'extraction guidée : les cookies sont transmis au téléchargement.")
        toolNote.font = .systemFont(ofSize: 11)
        toolNote.textColor = .secondaryLabelColor
        toolNote.widthAnchor.constraint(equalToConstant: 540).isActive = true
        stack.addArrangedSubview(toolNote)

        // Nommage
        stack.addArrangedSubview(section("Nommage"))
        fileNameField.target = self
        fileNameField.action = #selector(fieldChanged(_:))
        stack.addArrangedSubview(labeledRow("Modèle de nom", fileNameField, width: 180))
        let namingNote = NSTextField(wrappingLabelWithString: "Variables yt-dlp : %(title)s, %(id)s, %(ext)s, %(uploader)s.")
        namingNote.font = .systemFont(ofSize: 11)
        namingNote.textColor = .secondaryLabelColor
        stack.addArrangedSubview(namingNote)

        window?.contentView = scroll
    }

    private func section(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        let stack = NSStackView(views: [label])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 2, right: 0)
        return stack
    }

    private func labeledRow(_ title: String, _ control: NSView, width: CGFloat) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        label.alignment = .right
        label.textColor = .labelColor
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return row
    }

    // MARK: Data

    func reload() {
        let settings = store.settings
        directoryField.stringValue = settings.downloadDirectory
        proxyField.stringValue = settings.proxyURL
        userAgentField.stringValue = settings.userAgent
        fileNameField.stringValue = settings.fileNameTemplate
        ytdlpField.stringValue = settings.ytdlpPath
        ffmpegField.stringValue = settings.ffmpegPath
        headersView.string = settings.extraHeaders

        qualityPopup.selectItem(withTag: settings.maxHeight)
        if qualityPopup.indexOfSelectedItem < 0 { qualityPopup.selectItem(at: 0) }

        if let index = HistoryPolicy.options.firstIndex(of: settings.historyRetentionDays) {
            historyPopup.selectItem(at: index)
        } else {
            historyPopup.selectItem(at: 0)
        }
        updateHistoryNote()

        if let index = audioFormats.firstIndex(of: settings.audioFormat) {
            audioFormatPopup.selectItem(at: index)
        }
        if let index = browsers.firstIndex(of: settings.cookiesFromBrowser) {
            cookiesPopup.selectItem(at: index)
        }

        askSwitch.state = settings.askForQuality ? .on : .off
        audioSwitch.state = settings.audioOnly ? .on : .off
        mp4Switch.state = settings.forceMP4 ? .on : .off
        openSwitch.state = settings.openWhenDone ? .on : .off
        insecureSwitch.state = settings.insecureTLS ? .on : .off
        popupSwitch.state = settings.blockPopups ? .on : .off
        concurrentStepper.integerValue = settings.maxConcurrent
        concurrentLabel.stringValue = "\(settings.maxConcurrent)"
        audioFormatPopup.isEnabled = settings.audioOnly

        updateToolStatus()
    }

    private func updateHistoryNote() {
        let days = store.settings.historyRetentionDays
        let retention: String
        if days == 0 {
            retention = "L'historique est conservé indéfiniment, jusqu'à ce que tu l'effaces."
        } else {
            retention = "Les entrées de plus de \(days) \(days == 1 ? "jour" : "jours") sont supprimées automatiquement."
        }
        historyNote.stringValue = "Les téléchargements terminés restent disponibles pour être relancés, même après avoir vidé la file. " + retention + " Les fichiers déjà téléchargés ne sont jamais supprimés par cette limite."
    }

    private func updateToolStatus() {
        let ytdlp = store.ytdlpPath
        ytdlpStatus.stringValue = ytdlp ?? "introuvable — « brew install yt-dlp »"
        ytdlpStatus.textColor = ytdlp == nil ? .systemRed : .secondaryLabelColor
        ytdlpStatus.lineBreakMode = .byTruncatingMiddle
        ytdlpStatus.toolTip = ytdlp

        let ffmpeg = store.ffmpegPath
        ffmpegStatus.stringValue = ffmpeg ?? "introuvable"
        ffmpegStatus.textColor = ffmpeg == nil ? .systemRed : .secondaryLabelColor
        ffmpegStatus.lineBreakMode = .byTruncatingMiddle
        ffmpegStatus.toolTip = ffmpeg
    }

    // MARK: Actions

    @objc private func fieldChanged(_ sender: NSTextField) {
        switch sender {
        case directoryField: store.settings.downloadDirectory = sender.stringValue
        case proxyField: store.settings.proxyURL = sender.stringValue
        case userAgentField: store.settings.userAgent = sender.stringValue
        case fileNameField: store.settings.fileNameTemplate = sender.stringValue
        case ytdlpField:
            store.settings.ytdlpPath = sender.stringValue
            updateToolStatus()
        case ffmpegField:
            store.settings.ffmpegPath = sender.stringValue
            updateToolStatus()
        default: break
        }
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        switch sender {
        case qualityPopup:
            store.settings.maxHeight = sender.selectedItem?.tag ?? 0
        case historyPopup:
            let index = sender.indexOfSelectedItem
            if index >= 0 && index < HistoryPolicy.options.count {
                store.settings.historyRetentionDays = HistoryPolicy.options[index]
                updateHistoryNote()
            }
        case audioFormatPopup:
            let index = sender.indexOfSelectedItem
            if index >= 0 && index < audioFormats.count {
                store.settings.audioFormat = audioFormats[index]
            }
        case cookiesPopup:
            let index = sender.indexOfSelectedItem
            if index >= 0 && index < browsers.count {
                store.settings.cookiesFromBrowser = browsers[index]
            }
        default:
            break
        }
    }

    @objc private func switchChanged(_ sender: NSSwitch) {
        let on = sender.state == .on
        switch sender {
        case askSwitch: store.settings.askForQuality = on
        case audioSwitch:
            store.settings.audioOnly = on
            audioFormatPopup.isEnabled = on
        case mp4Switch: store.settings.forceMP4 = on
        case openSwitch: store.settings.openWhenDone = on
        case insecureSwitch: store.settings.insecureTLS = on
        case popupSwitch: store.settings.blockPopups = on
        default: break
        }
    }

    @objc private func stepperChanged(_ sender: NSStepper) {
        store.settings.maxConcurrent = sender.integerValue
        concurrentLabel.stringValue = "\(sender.integerValue)"
    }

    func textDidChange(_ notification: Notification) {
        store.settings.extraHeaders = headersView.string
    }

    // MARK: - Smoke helpers

    var debugHistoryRetentionCount: Int { historyPopup.numberOfItems }
    var debugHistoryRetentionTitle: String { historyPopup.titleOfSelectedItem ?? "" }
    var debugHistoryNoteText: String { historyNote.stringValue }

    @discardableResult
    func debugSelectHistoryRetention(days: Int) -> Bool {
        guard let index = HistoryPolicy.options.firstIndex(of: days) else { return false }
        historyPopup.selectItem(at: index)
        popupChanged(historyPopup)
        return true
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = store.settings.downloadURL
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.downloadDirectory = url.path
            directoryField.stringValue = url.path
        }
    }
}
