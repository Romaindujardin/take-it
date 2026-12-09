import AppKit
import ImageIO

// MARK: - Detected image

/// One picture found in the page (or in one of its frames).
struct PageImage: Identifiable, Equatable {
    var id = UUID()
    var url: String
    var page: String?
    var width: Int = 0
    var height: Int = 0
    var alt: String?
    var addedAt = Date()

    static func == (lhs: PageImage, rhs: PageImage) -> Bool { lhs.url == rhs.url }

    var host: String { URL(string: url)?.host ?? "" }

    var sizeLabel: String {
        width > 0 && height > 0 ? "\(width) × \(height)" : host
    }

    /// The name kept on disk, derived from the URL and falling back on the alt text.
    var suggestedFileName: String {
        let raw = (URL(string: url)?.lastPathComponent ?? "").removingPercentEncoding ?? ""
        let name: String
        if !raw.isEmpty {
            name = raw
        } else if let alt, !alt.isEmpty {
            name = alt
        } else {
            name = "image"
        }
        return Engine.sanitizedFileName(name, fallback: "image")
    }
}

// MARK: - Formats

enum ImageFormats {
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif",
                                          "svg", "bmp", "tiff", "tif", "ico", "heic"]

    static func extensionForMIME(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/avif": return "avif"
        case "image/svg+xml": return "svg"
        case "image/bmp": return "bmp"
        case "image/tiff": return "tiff"
        case "image/x-icon", "image/vnd.microsoft.icon": return "ico"
        case "image/heic", "image/heif": return "heic"
        default: return nil
        }
    }

    /// A picture URL sometimes answers with the site's HTML page (login wall,
    /// error page): saving that as an image would be worse than failing.
    static func isWebPage(_ mime: String) -> Bool {
        let value = mime.lowercased()
        return value.hasPrefix("text/")
            || value == "application/json"
            || value == "application/xhtml+xml"
    }

    /// Adds or corrects the extension so the Finder opens the file properly.
    static func fileName(for image: PageImage, mime: String) -> String {
        var name = image.suggestedFileName
        let current = (name as NSString).pathExtension.lowercased()
        guard let mimeExtension = extensionForMIME(mime) else { return name }
        if current.isEmpty {
            name += ".\(mimeExtension)"
        } else if !extensions.contains(current) {
            name = (name as NSString).deletingPathExtension + ".\(mimeExtension)"
        }
        return name
    }
}

// MARK: - Redirects

/// Cookies are session material: they must never follow a redirect to another
/// host. Referer may follow, exactly like the media downloader does.
enum RedirectPolicy {
    static func clean(_ request: URLRequest, originalHost: String) -> URLRequest {
        guard let targetHost = request.url?.host?.lowercased(),
              !DirectDownload.sameCookieDomain(originalHost, targetHost) else {
            return request
        }
        var redirected = request
        for name in ["Cookie", "Authorization", "Proxy-Authorization"] {
            redirected.setValue(nil, forHTTPHeaderField: name)
        }
        return redirected
    }
}

// MARK: - Session delegate

/// Shared delegate for the image pipeline: it honours the app's relaxed TLS mode
/// and strips cookies when a redirect leaves the original host. It is a separate
/// object because URLSession keeps it alive for the whole session.
final class ImageSessionDelegate: NSObject, URLSessionTaskDelegate {
    private let insecureTLS: Bool

    init(insecureTLS: Bool) {
        self.insecureTLS = insecureTLS
        super.init()
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if insecureTLS,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        let originalHost = task.originalRequest?.url?.host?.lowercased() ?? ""
        completionHandler(RedirectPolicy.clean(request, originalHost: originalHost))
    }
}

// MARK: - Thumbnails

/// Loads the panel's previews, four at a time, and remembers them by URL. It
/// follows the app's network settings (proxy, relaxed TLS) and the redirect
/// policy, like the media downloader.
final class ImageThumbnailLoader: NSObject {
    static let shared = ImageThumbnailLoader()

    private let cache = NSCache<NSString, NSImage>()
    private var session: URLSession
    private var sessionDelegate: ImageSessionDelegate
    private var sessionKey = ""
    private var pending: [String: [(NSImage?) -> Void]] = [:]
    private var headersByURL: [String: [String: String]] = [:]
    private var order: [String] = []
    private var failures: Set<String> = []
    private var running = 0
    private var generation = 0
    private let limit = 4

    private override init() {
        let delegate = ImageSessionDelegate(insecureTLS: false)
        sessionDelegate = delegate
        session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        super.init()
        cache.countLimit = 240
        // Previews are bounded by their decoded size, not only by count.
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    /// The previews must obey the same proxy and TLS settings as the downloads,
    /// otherwise the panel looks broken in a supported configuration.
    func configure(proxy: String, insecureTLS: Bool) {
        let key = "\(proxy)|\(insecureTLS)"
        guard key != sessionKey else { return }
        sessionKey = key
        // Requests started under the previous configuration will never call back:
        // their late completions are dropped by the generation guard.
        generation += 1
        session.invalidateAndCancel()
        pending.removeAll()
        headersByURL.removeAll()
        order.removeAll()
        running = 0
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        if let dictionary = Engine.proxyDictionary(from: proxy) {
            configuration.connectionProxyDictionary = dictionary
        }
        let delegate = ImageSessionDelegate(insecureTLS: insecureTLS)
        sessionDelegate = delegate
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func load(url: String, headers: [String: String], completion: @escaping (NSImage?) -> Void) {
        if let cached = cache.object(forKey: url as NSString) {
            completion(cached)
            return
        }
        if failures.contains(url) {
            completion(nil)
            return
        }
        if pending[url] != nil {
            pending[url]?.append(completion)
            return
        }
        pending[url] = [completion]
        headersByURL[url] = headers
        order.append(url)
        pump()
    }

    /// A new page (or a new rescan) may have fixed a picture that failed before.
    func clearFailures() {
        failures.removeAll()
    }

    private func pump() {
        var starts: [(String, [String: String])] = []
        while running < limit, !order.isEmpty {
            let url = order.removeFirst()
            running += 1
            starts.append((url, headersByURL[url] ?? [:]))
        }
        for (url, headers) in starts { fetch(url: url, headers: headers) }
    }

    private func fetch(url: String, headers: [String: String]) {
        guard let target = URL(string: url) else {
            finish(url: url, image: nil)
            return
        }
        var request = URLRequest(url: target)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let generation = self.generation
        session.dataTask(with: request) { [weak self] data, _, _ in
            var image: NSImage?
            if let data, !data.isEmpty, data.count <= 25_000_000 {
                image = Self.preview(from: data)
            }
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.finish(url: url, image: image)
            }
        }.resume()
    }

    /// A gallery can hold hundreds of originals: keep a thumbnail, not the full
    /// decoded picture, so the panel cannot grow to hundreds of megabytes.
    private static func preview(from data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return NSImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 480
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(data: data)
        }
        return NSImage(cgImage: thumbnail,
                       size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }

    private static func cost(of image: NSImage) -> Int {
        max(1, Int(image.size.width) * Int(image.size.height) * 4)
    }

    private func finish(url: String, image: NSImage?) {
        if let image {
            cache.setObject(image, forKey: url as NSString, cost: Self.cost(of: image))
        } else {
            failures.insert(url)
        }
        let callbacks = pending.removeValue(forKey: url) ?? []
        headersByURL[url] = nil
        running -= 1
        for callback in callbacks { callback(image) }
        pump()
    }
}

// MARK: - Download

/// Downloads the selected pictures with the guided browser's cookies, Referer
/// and user agent, like the media downloader does.
final class ImageDownloader: NSObject {
    private struct Job {
        let image: PageImage
        let referer: String?
        let cookie: String
        let userAgent: String
        let extraHeaders: [(String, String)]
    }

    private var session: URLSession!
    private var sessionDelegate: ImageSessionDelegate?
    private let writeQueue = DispatchQueue(label: "com.romain.takeit.images.write")
    private var jobs: [Job] = []
    private var running = 0
    private let limit = 3
    private var cancelled = false
    private var directory: URL?
    private var onResult: ((PageImage, Result<URL, Error>) -> Void)?
    private var onFinished: (() -> Void)?

    init(proxy: String, insecureTLS: Bool) {
        super.init()
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 300
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let dictionary = Engine.proxyDictionary(from: proxy) {
            configuration.connectionProxyDictionary = dictionary
        }
        let delegate = ImageSessionDelegate(insecureTLS: insecureTLS)
        sessionDelegate = delegate
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func start(images: [PageImage],
               cookies: [HTTPCookie],
               userAgent: String,
               extraHeaders: [(String, String)],
               directory: URL,
               onResult: @escaping (PageImage, Result<URL, Error>) -> Void,
               onFinished: @escaping () -> Void) {
        self.directory = directory
        self.onResult = onResult
        self.onFinished = onFinished
        jobs = images.map { image in
            Job(image: image,
                referer: image.page,
                cookie: CookieJar.header(for: image.url, cookies: cookies),
                userAgent: userAgent,
                extraHeaders: extraHeaders)
        }
        pump()
    }

    func cancel() {
        cancelled = true
        jobs.removeAll()
        // Cancelled tasks must not be reported as failed pictures.
        onResult = nil
        onFinished = nil
        directory = nil
        session.getAllTasks { tasks in
            for task in tasks { task.cancel() }
        }
        session.finishTasksAndInvalidate()
    }

    private func pump() {
        guard !cancelled else { return }
        while running < limit, !jobs.isEmpty {
            let job = jobs.removeFirst()
            running += 1
            request(job)
        }
    }

    private func request(_ job: Job) {
        guard let url = URL(string: job.image.url) else {
            finish(job, .failure(Self.error("Lien d'image invalide.")))
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        if let referer = job.referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }
        if !job.cookie.isEmpty {
            request.setValue(job.cookie, forHTTPHeaderField: "Cookie")
        }
        if !job.userAgent.isEmpty {
            request.setValue(job.userAgent, forHTTPHeaderField: "User-Agent")
        }
        for (name, value) in job.extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let result = self.save(job: job, data: data, response: response, error: error)
            DispatchQueue.main.async { self.finish(job, result) }
        }.resume()
    }

    private func save(job: Job, data: Data?, response: URLResponse?, error: Error?) -> Result<URL, Error> {
        if let error { return .failure(error) }
        guard let response = response as? HTTPURLResponse else {
            return .failure(Self.error("Réponse réseau invalide."))
        }
        guard (200...299).contains(response.statusCode) else {
            return .failure(Self.error("HTTP \(response.statusCode)."))
        }
        let mime = (response.mimeType ?? "").lowercased()
        if ImageFormats.isWebPage(mime) {
            return .failure(Self.error("Ce lien renvoie une page web, pas une image."))
        }
        guard let data, !data.isEmpty else {
            return .failure(Self.error("Image vide."))
        }
        guard let directory else {
            return .failure(Self.error("Dossier de téléchargement introuvable."))
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Naming and writing are serialized: three tasks sharing one file name
        // would otherwise pick the same free name and overwrite each other.
        return writeQueue.sync { () -> Result<URL, Error> in
            let name = ImageFormats.fileName(for: job.image, mime: mime)
            let destination = Engine.uniqueDestination(in: directory, fileName: name)
            do {
                try data.write(to: destination, options: .atomic)
                return .success(destination)
            } catch {
                return .failure(error)
            }
        }
    }

    private func finish(_ job: Job, _ result: Result<URL, Error>) {
        running -= 1
        onResult?(job.image, result)
        if jobs.isEmpty && running == 0 {
            let done = onFinished
            onFinished = nil
            onResult = nil
            directory = nil
            // URLSession keeps its delegate until invalidation: without this the
            // downloader would outlive its batch.
            session.finishTasksAndInvalidate()
            done?()
        } else {
            pump()
        }
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "Take It", code: -3, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

// MARK: - Tile

enum ImageTileStatus {
    case idle
    case downloading
    case done
    case failed(String)
}

final class ImageTileView: NSView {
    var onToggle: (() -> Void)?
    private(set) var imageURL = ""

    private let thumb = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let checkBadge = NSImageView()
    private let stateBadge = NSImageView()
    private let spinner = NSProgressIndicator()
    private var baseDetail = ""
    private var selectedImage = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.imageAlignment = .alignCenter
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 6
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.25).cgColor

        nameLabel.font = .systemFont(ofSize: 11)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.textColor = .labelColor
        nameLabel.refusesFirstResponder = true

        detailLabel.font = .systemFont(ofSize: 10)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.refusesFirstResponder = true

        checkBadge.image = NSImage(systemSymbolName: "checkmark.circle.fill",
                                   accessibilityDescription: "Sélectionnée")
        checkBadge.contentTintColor = .controlAccentColor
        checkBadge.isHidden = true

        stateBadge.isHidden = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.isHidden = true

        for view in [thumb, nameLabel, detailLabel, checkBadge, stateBadge, spinner] as [NSView] {
            addSubview(view)
        }
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    /// A loaded preview, not just the placeholder.
    var hasThumbnail: Bool { thumb.image != nil }

    override func updateLayer() {
        layer?.cornerRadius = 9
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        layer?.borderWidth = selectedImage ? 2 : 1
        layer?.borderColor = (selectedImage
            ? NSColor.controlAccentColor
            : NSColor.separatorColor.withAlphaComponent(0.5)).cgColor
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        thumb.frame = NSRect(x: 6, y: 6, width: max(0, width - 12), height: 112)
        nameLabel.frame = NSRect(x: 8, y: 122, width: max(0, width - 16), height: 16)
        detailLabel.frame = NSRect(x: 8, y: 140, width: max(0, width - 16), height: 14)
        checkBadge.frame = NSRect(x: width - 26, y: 10, width: 18, height: 18)
        stateBadge.frame = NSRect(x: 10, y: 94, width: 18, height: 18)
        spinner.frame = NSRect(x: (width - 16) / 2, y: 6 + (112 - 16) / 2, width: 16, height: 16)
    }

    /// The labels must not swallow the click: the whole tile toggles.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0 else { return nil }
        return frame.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        click()
    }

    func click() {
        onToggle?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    func configure(image: PageImage, selected: Bool, status: ImageTileStatus, thumbnail: NSImage?) {
        imageURL = image.url
        baseDetail = image.sizeLabel
        nameLabel.stringValue = image.suggestedFileName
        nameLabel.toolTip = image.url
        detailLabel.stringValue = baseDetail
        detailLabel.toolTip = nil
        thumb.image = thumbnail
        setAccessibilityLabel(image.alt?.isEmpty == false ? image.alt! : image.suggestedFileName)
        selectedImage = selected
        checkBadge.isHidden = !selected
        needsDisplay = true
        applyStatus(status)
    }

    func updateSelection(_ selected: Bool) {
        selectedImage = selected
        checkBadge.isHidden = !selected
        needsDisplay = true
    }

    func setThumbnail(_ image: NSImage) {
        thumb.image = image
    }

    func applyStatus(_ status: ImageTileStatus) {
        switch status {
        case .idle:
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            stateBadge.isHidden = true
            detailLabel.stringValue = baseDetail
            detailLabel.textColor = .secondaryLabelColor
            detailLabel.toolTip = nil
        case .downloading:
            spinner.isHidden = false
            spinner.startAnimation(nil)
            stateBadge.isHidden = true
            detailLabel.stringValue = "Téléchargement…"
            detailLabel.textColor = .secondaryLabelColor
        case .done:
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            stateBadge.isHidden = true
            detailLabel.stringValue = "Téléchargée"
            detailLabel.textColor = .systemGreen
            detailLabel.toolTip = nil
        case .failed(let message):
            spinner.stopAnimation(nil)
            spinner.isHidden = true
            stateBadge.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                       accessibilityDescription: "Échec")
            stateBadge.contentTintColor = .systemOrange
            stateBadge.toolTip = message
            stateBadge.isHidden = false
            detailLabel.stringValue = message
            detailLabel.textColor = .systemRed
            detailLabel.toolTip = message
        }
    }
}

// MARK: - Grid

final class ImageGridView: NSView {
    private(set) var tiles: [ImageTileView] = []
    let tileWidth: CGFloat = 158
    let tileHeight: CGFloat = 166
    let gap: CGFloat = 12
    let inset: CGFloat = 14

    override var isFlipped: Bool { true }

    func setTiles(_ newTiles: [ImageTileView]) {
        for tile in tiles { tile.removeFromSuperview() }
        tiles = newTiles
        for tile in newTiles { addSubview(tile) }
        layoutTiles()
    }

    func layoutTiles() {
        let columns = columnCount(for: bounds.width)
        for (index, tile) in tiles.enumerated() {
            let row = index / columns
            let column = index % columns
            tile.frame = NSRect(x: inset + CGFloat(column) * (tileWidth + gap),
                                y: inset + CGFloat(row) * (tileHeight + gap),
                                width: tileWidth,
                                height: tileHeight)
        }
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let columns = columnCount(for: width)
        let rows = (tiles.count + columns - 1) / columns
        guard rows > 0 else { return 0 }
        return inset * 2 + CGFloat(rows) * tileHeight + CGFloat(rows - 1) * gap
    }

    private func columnCount(for width: CGFloat) -> Int {
        let usable = max(tileWidth, width - inset * 2)
        return max(1, Int((usable + gap) / (tileWidth + gap)))
    }
}

// MARK: - Window

final class ImageBrowserRootView: NSView {
    var onLayout: (() -> Void)?

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        onLayout?()
    }
}

/// The image export panel: every picture detected in the page, with thumbnails,
/// multi-selection and a download that saves them next to the media downloads.
final class ImageBrowserPanelController: NSViewController {
    /// The bubble is anchored to the toolbar icon, not opened as a window.
    static let popoverSize = NSSize(width: 620, height: 560)

    /// Pictures of the page, newest first.
    var imagesProvider: (() -> [PageImage])?
    /// URL of the page the panel is showing, so a navigation resets selection.
    var pageProvider: (() -> String?)?
    /// Asks the web view to look again at the current page.
    var rescanHandler: (() -> Void)?
    /// Cookies of the guided browser session, used for thumbnails and downloads.
    var cookiesProvider: ((@escaping ([HTTPCookie]) -> Void) -> Void)?
    /// Tests download into a temporary folder instead of the user's.
    var downloadDirectoryOverride: URL?

    private let grid = ImageGridView()
    private let scroll = NSScrollView()
    private let titleLabel = NSTextField(labelWithString: "Images de la page")
    private let countLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let selectAllButton = ClosureButton(title: "Tout sélectionner") {}
    private let downloadButton = ClosureButton(title: "Télécharger") {}
    private let rescanButton = ClosureButton(symbol: "arrow.clockwise",
                                             tooltip: "Rechercher les images à nouveau") {}
    private let folderButton = ClosureButton(title: "Dossier") {}
    private let separator = NSBox()
    /// Queried before refreshing, so a closed bubble does no background work.
    var isPresented: (() -> Bool)?

    private var currentImages: [PageImage] = []
    private var currentURLs: [String] = []
    private var currentPage = ""
    private var knownURLs: Set<String> = []
    private var selected: Set<String> = []
    private var states: [String: ImageTileStatus] = [:]
    private var tiles: [ImageTileView] = []
    private var sessionCookies: [HTTPCookie] = []
    private var downloader: ImageDownloader?
    private var isDownloading = false
    private var succeeded = 0
    private var failed = 0
    private var batchTotal = 0
    private var downloadCompletion: ((Int, Int) -> Void)?
    private var refreshItem: DispatchWorkItem?
    private var renderGeneration = 0
    private var downloadEpoch = 0

    init() {
        super.init(nibName: nil, bundle: nil)
        buildContent()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var settings: AppSettings { DownloadStore.shared.settings }

    private var downloadDirectory: URL {
        downloadDirectoryOverride ?? settings.downloadURL
    }

    // MARK: Content

    private func buildContent() {
        let root = ImageBrowserRootView(frame: NSRect(origin: .zero, size: Self.popoverSize))
        root.wantsLayer = true
        root.layer?.backgroundColor = LauncherPalette.cream.cgColor
        root.onLayout = { [weak self] in self?.layoutContent() }

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle

        for button in [selectAllButton, downloadButton, folderButton] {
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11)
        }
        rescanButton.controlSize = .small
        rescanButton.font = .systemFont(ofSize: 11)

        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.autohidesScrollers = true

        separator.boxType = .separator

        selectAllButton.onClick = { [weak self] in self?.toggleSelectAll() }
        downloadButton.onClick = { [weak self] in self?.downloadSelected() }
        rescanButton.onClick = { [weak self] in self?.rescan() }
        folderButton.onClick = { [weak self] in self?.revealFolder() }

        for view in [titleLabel, countLabel, selectAllButton, downloadButton,
                     rescanButton, scroll, separator, statusLabel, folderButton] as [NSView] {
            root.addSubview(view)
        }
        view = root

        updateChrome()
        layoutContent()
    }

    private func layoutContent() {
        guard let root = view as? ImageBrowserRootView else { return }
        let bounds = root.bounds
        let header: CGFloat = 46
        let footer: CGFloat = 38

        titleLabel.frame = NSRect(x: 16, y: (header - 18) / 2, width: 160, height: 18)

        var right = bounds.width - 16
        let downloadWidth: CGFloat = 150
        downloadButton.frame = NSRect(x: right - downloadWidth, y: 10,
                                      width: downloadWidth, height: 26)
        right -= downloadWidth + 8
        let selectWidth: CGFloat = 150
        selectAllButton.frame = NSRect(x: right - selectWidth, y: 10,
                                       width: selectWidth, height: 26)
        right -= selectWidth + 8
        rescanButton.frame = NSRect(x: right - 28, y: 10, width: 28, height: 26)

        // The count yields to the buttons on a narrow window instead of overlapping.
        let countWidth = max(0, rescanButton.frame.minX - 8 - 182)
        countLabel.frame = NSRect(x: 182, y: (header - 16) / 2, width: countWidth, height: 16)

        scroll.frame = NSRect(x: 0, y: header, width: bounds.width,
                              height: max(0, bounds.height - header - footer))
        separator.frame = NSRect(x: 0, y: bounds.height - footer,
                                 width: bounds.width, height: 1)
        statusLabel.frame = NSRect(x: 16, y: bounds.height - footer + 11,
                                   width: max(0, bounds.width - 16 - 80 - 16), height: 16)
        folderButton.frame = NSRect(x: bounds.width - 16 - 76, y: bounds.height - footer + 7,
                                    width: 76, height: 24)
        layoutGrid()
    }

    private func layoutGrid() {
        let width = max(1, scroll.contentSize.width)
        let height = max(scroll.contentSize.height, grid.preferredHeight(forWidth: width))
        grid.frame = NSRect(x: 0, y: 0, width: width, height: height)
        grid.layoutTiles()
    }

    // MARK: Lifecycle

    /// A reopened bubble shows the current page, never the previous grid.
    /// Cookies are loaded first so the grid and its previews are built once.
    func prepareForPopover() {
        view.frame = NSRect(origin: .zero, size: Self.popoverSize)
        loadSessionCookies { [weak self] in
            self?.refresh(force: true)
        }
    }

    /// Coalesces the burst of pictures a page sends while it loads. A closed
    /// bubble does not rebuild or fetch previews for a window nobody sees.
    func scheduleRefresh() {
        guard isPresented?() == true else { return }
        refreshItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    /// Called when the guided window closes: no download should outlive it.
    func cancelPendingWork() {
        refreshItem?.cancel()
        // A cookies callback still in flight belongs to the closed panel.
        downloadEpoch += 1
        downloader?.cancel()
        downloader = nil
        isDownloading = false
        downloadCompletion = nil
        // Do not reopen on a stale "N échec(s)" summary from the cancelled batch.
        statusLabel.stringValue = ""
        // A cancelled batch must not leave spinners behind when reopened.
        states = states.mapValues { status -> ImageTileStatus in
            if case .downloading = status { return .idle }
            return status
        }
    }

    // MARK: Refresh

    private func refresh(force: Bool = false) {
        let images = imagesProvider?() ?? []
        let urls = images.map(\.url)
        let page = pageProvider?() ?? ""

        var reset = false
        if page != currentPage {
            // Another page: every picture is new again and starts selected.
            currentPage = page
            reset = true
        } else if urls.isEmpty && !currentURLs.isEmpty {
            // Same page reloaded: the list was emptied by the navigation.
            reset = true
        }
        if reset {
            knownURLs.removeAll()
            selected.removeAll()
            states.removeAll()
        }

        let changed = urls != currentURLs
        currentImages = images
        if changed || force || reset {
            if changed || reset {
                currentURLs = urls
                selected = selected.intersection(Set(urls))
                for url in urls where !knownURLs.contains(url) {
                    knownURLs.insert(url)
                    selected.insert(url)
                }
                states = states.filter { urls.contains($0.key) }
            }
            rebuildTiles()
        } else {
            updateTileStates()
        }
        updateChrome()
    }

    private func rebuildTiles() {
        renderGeneration += 1
        let generation = renderGeneration
        ImageThumbnailLoader.shared.configure(proxy: settings.proxyURL,
                                              insecureTLS: settings.insecureTLS)
        let images = currentImages
        var newTiles: [ImageTileView] = []
        newTiles.reserveCapacity(images.count)
        for image in images {
            let tile = ImageTileView()
            tile.configure(image: image,
                           selected: selected.contains(image.url),
                           status: states[image.url] ?? .idle,
                           thumbnail: nil)
            tile.onToggle = { [weak self] in self?.toggle(image.url) }
            newTiles.append(tile)
            ImageThumbnailLoader.shared.load(url: image.url, headers: headers(for: image)) { [weak self] thumbnail in
                guard let self, let thumbnail, generation == self.renderGeneration else { return }
                tile.setThumbnail(thumbnail)
            }
        }
        tiles = newTiles
        grid.setTiles(newTiles)
        layoutGrid()
    }

    private func headers(for image: PageImage) -> [String: String] {
        var result: [String: String] = [:]
        if !settings.userAgent.isEmpty { result["User-Agent"] = settings.userAgent }
        if let page = image.page, !page.isEmpty { result["Referer"] = page }
        let cookie = CookieJar.header(for: image.url, cookies: sessionCookies)
        if !cookie.isEmpty { result["Cookie"] = cookie }
        for (name, value) in settings.extraHeaderLines { result[name] = value }
        return result
    }

    private func loadSessionCookies(then completion: @escaping () -> Void) {
        guard let cookiesProvider else {
            completion()
            return
        }
        cookiesProvider { [weak self] cookies in
            guard let self else { return }
            self.sessionCookies = cookies
            completion()
        }
    }

    private func updateChrome() {
        countLabel.stringValue = currentImages.isEmpty ? "aucune image" : "\(currentImages.count) image(s)"
        let selectedCount = selected.count
        downloadButton.title = "Télécharger (\(selectedCount))"
        downloadButton.isEnabled = selectedCount > 0 && !isDownloading
        selectAllButton.title = (!currentImages.isEmpty && selectedCount == currentImages.count)
            ? "Tout désélectionner"
            : "Tout sélectionner"
        selectAllButton.isEnabled = !currentImages.isEmpty && !isDownloading
        rescanButton.isEnabled = !isDownloading

        if !isDownloading {
            let emptyMessage = "Aucune image détectée pour le moment. Lance la page puis actualise."
            if currentImages.isEmpty {
                statusLabel.stringValue = emptyMessage
            } else if statusLabel.stringValue.isEmpty || statusLabel.stringValue == emptyMessage {
                statusLabel.stringValue = "Clique une image pour la sélectionner ou la désélectionner, puis télécharge."
            }
        }
    }

    // MARK: Selection

    private func toggle(_ url: String) {
        if selected.contains(url) {
            selected.remove(url)
        } else {
            selected.insert(url)
        }
        updateTileSelection()
        updateChrome()
    }

    private func toggleSelectAll() {
        if selected.count == currentImages.count {
            selected.removeAll()
        } else {
            selected = Set(currentImages.map(\.url))
        }
        updateTileSelection()
        updateChrome()
    }

    private func updateTileSelection() {
        for tile in tiles {
            tile.updateSelection(selected.contains(tile.imageURL))
        }
    }

    private func updateTileStates() {
        for tile in tiles {
            tile.applyStatus(states[tile.imageURL] ?? .idle)
        }
    }

    // MARK: Actions

    private func rescan() {
        ImageThumbnailLoader.shared.clearFailures()
        rescanHandler?()
        statusLabel.stringValue = "Recherche des images…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            self.refresh()
            // Nothing new: do not leave the search message behind.
            if !self.isDownloading { self.statusLabel.stringValue = "" }
            self.updateChrome()
        }
    }

    private func revealFolder() {
        let directory = downloadDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }

    private func downloadSelected(completion: ((Int, Int) -> Void)? = nil) {
        guard !isDownloading else { return }
        let images = currentImages.filter { selected.contains($0.url) }
        guard !images.isEmpty else { return }

        isDownloading = true
        succeeded = 0
        failed = 0
        batchTotal = images.count
        downloadCompletion = completion
        downloadEpoch += 1
        let epoch = downloadEpoch
        for image in images { states[image.url] = .downloading }
        updateTileStates()
        updateChrome()
        statusLabel.stringValue = "Téléchargement de \(images.count) image(s)…"

        let directory = downloadDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = DownloadStore.shared.settings

        let start: ([HTTPCookie]) -> Void = { [weak self] cookies in
            guard let self else { return }
            let downloader = ImageDownloader(proxy: settings.proxyURL,
                                             insecureTLS: settings.insecureTLS)
            self.downloader = downloader
            downloader.start(images: images,
                             cookies: cookies,
                             userAgent: settings.userAgent,
                             extraHeaders: settings.extraHeaderLines,
                             directory: directory,
                             onResult: { [weak self] image, result in
                                 guard let self else { return }
                                 switch result {
                                 case .success:
                                     self.succeeded += 1
                                     self.states[image.url] = .done
                                 case .failure(let error):
                                     self.failed += 1
                                     self.states[image.url] = .failed(error.localizedDescription)
                                 }
                                 self.updateTileStates()
                                 self.statusLabel.stringValue =
                                     "Téléchargement… \(self.succeeded + self.failed)/\(self.batchTotal)"
                             },
                             onFinished: { [weak self] in
                                 guard let self else { return }
                                 self.isDownloading = false
                                 self.downloader = nil
                                 self.updateChrome()
                                 self.statusLabel.stringValue = self.failed == 0
                                     ? "\(self.succeeded) image(s) téléchargée(s) dans \(directory.path)."
                                     : "\(self.succeeded) image(s) téléchargée(s), \(self.failed) échec(s)."
                                 self.updateTileStates()
                                 let completion = self.downloadCompletion
                                 self.downloadCompletion = nil
                                 completion?(self.succeeded, self.failed)
                             })
        }

        if let cookiesProvider {
            cookiesProvider { [weak self] cookies in
                guard let self, self.downloadEpoch == epoch, self.isDownloading else { return }
                self.sessionCookies = cookies
                start(cookies)
            }
        } else {
            start([])
        }
    }

    // MARK: Diagnostics

    var debugTileCount: Int { tiles.count }
    var debugSelectedCount: Int { selected.count }
    var debugThumbnailCount: Int { tiles.filter(\.hasThumbnail).count }
    var debugIsDownloading: Bool { isDownloading }
    var debugDownloadSummary: String { "\(succeeded) \(failed)" }
    var debugDownloadButtonTitle: String { downloadButton.title }

    func debugSetDownloadDirectory(_ directory: URL) {
        downloadDirectoryOverride = directory
    }

    func debugClickDownload() {
        downloadButton.performClick(nil)
    }

    func debugToggleTile(matching suffix: String) {
        guard let tile = tiles.first(where: { $0.imageURL.hasSuffix(suffix) }) else { return }
        if let event = NSEvent.mouseEvent(with: .leftMouseDown,
                                          location: NSPoint(x: 5, y: 5),
                                          modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime,
                                          windowNumber: view.window?.windowNumber ?? 0,
                                          context: nil,
                                          eventNumber: 0,
                                          clickCount: 1,
                                          pressure: 1) {
            tile.mouseDown(with: event)
        } else {
            tile.click()
        }
    }

    /// Renders the bubble in its normal (non-hold) state, so captures can show
    /// whether previews really painted instead of only counting loaded images.
    func debugCapture(to path: String) -> Bool {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard view.bounds.width > 0, view.bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
