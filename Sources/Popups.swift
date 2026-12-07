import AppKit
import WebKit

// MARK: - Shared WebKit helpers

/// Creates a real pop-up. `userInitiated` is true for a link the user clicked,
/// which a pop-up blocker must not swallow.
typealias PopupFactory = (WKWebViewConfiguration, URLRequest, URL?, Bool) -> WKWebView?

enum PopupPolicy {
    static func handle(webView: WKWebView,
                       configuration: WKWebViewConfiguration,
                       navigationAction: WKNavigationAction,
                       open: PopupFactory?) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        return open?(configuration,
                     navigationAction.request,
                     webView.url,
                     navigationAction.navigationType == .linkActivated)
    }
}

enum WebAuthentication {
    /// Handles proxy credentials, HTTP Basic/Digest/NTLM and the TLS-relaxed mode
    /// for both the guided browser and its pop-up windows.
    static func handle(_ challenge: URLAuthenticationChallenge,
                       in webView: WKWebView,
                       proxyURL: String,
                       insecureTLS: Bool,
                       completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.proxyType != nil,
           let credentials = Engine.proxyCredentials(from: proxyURL) {
            completionHandler(.useCredential,
                              URLCredential(user: credentials.user,
                                            password: credentials.password,
                                            persistence: .forSession))
            return
        }
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodHTTPBasic
            || method == NSURLAuthenticationMethodHTTPDigest
            || method == NSURLAuthenticationMethodNTLM {
            promptForLogin(challenge, in: webView, completionHandler: completionHandler)
            return
        }
        if insecureTLS,
           method == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    private static func promptForLogin(_ challenge: URLAuthenticationChallenge,
                                       in webView: WKWebView,
                                       completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Connexion à \(challenge.protectionSpace.host)"
        alert.informativeText = "Ce site demande un identifiant et un mot de passe."
        alert.addButton(withTitle: "Se connecter")
        alert.addButton(withTitle: "Annuler")
        let userField = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        userField.placeholderString = "Identifiant"
        let passwordField = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        passwordField.placeholderString = "Mot de passe"
        let fields = NSStackView(views: [userField, passwordField])
        fields.orientation = .vertical
        fields.spacing = 8
        fields.frame = NSRect(x: 0, y: 0, width: 280, height: 56)
        alert.accessoryView = fields
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                completionHandler(.useCredential,
                                  URLCredential(user: userField.stringValue,
                                                password: passwordField.stringValue,
                                                persistence: .forSession))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
        if let window = webView.window {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }
}

enum WebDialogs {
    static func alert(message: String, in webView: WKWebView, completion: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        present(alert, in: webView) { _ in completion() }
    }

    static func confirm(message: String, in webView: WKWebView, completion: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Annuler")
        present(alert, in: webView) { response in
            completion(response == .alertFirstButtonReturn)
        }
    }

    static func prompt(_ prompt: String,
                       defaultText: String?,
                       in webView: WKWebView,
                       completion: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Annuler")
        present(alert, in: webView) { response in
            completion(response == .alertFirstButtonReturn ? field.stringValue : nil)
        }
    }

    private static func present(_ alert: NSAlert,
                                in webView: WKWebView,
                                completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = webView.window {
            alert.beginSheetModal(for: window) { response in completion(response) }
        } else {
            completion(alert.runModal())
        }
    }
}

// MARK: - Pop-up window

/// A real WebKit pop-up, kept inside Take It. It reuses the opener's configuration,
/// so the injected sniffer reports its media to the guided browser's candidate list.
final class PopupWindowController: NSWindowController, NSWindowDelegate,
                                   WKNavigationDelegate, WKUIDelegate {
    static let maximum = 8
    /// Identifies pop-up windows among `NSApp.windows` for lifecycle checks.
    static let identifier = NSUserInterfaceItemIdentifier("takeit.popup")

    let webView: WKWebView
    var onPopup: PopupFactory?
    var onClose: (() -> Void)?
    var onMedia: ((String, String?) -> Void)?

    private let proxyURL: String
    private let insecureTLS: Bool
    /// Only a link the user clicked may take keyboard focus; a scripted pop-up
    /// must never interrupt typing in another window.
    private let userInitiated: Bool
    private var closed = false
    /// True only once the main document has finished loading; diagnostics use
    /// it to avoid evaluating scripts in the previous document.
    private(set) var didFinishLoading = false

    private let topBar = NSVisualEffectView()
    private let hostLabel = NSTextField(labelWithString: "Pop-up")
    private let backButton = NSButton()
    private let reloadButton = NSButton()
    private let spinner = NSProgressIndicator()
    private let separator = NSBox()

    init(configuration: WKWebViewConfiguration,
         userAgent: String,
         userInitiated: Bool,
         proxyURL: String,
         insecureTLS: Bool) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Pop-up — Take It"
        window.minSize = NSSize(width: 480, height: 320)
        window.isReleasedWhenClosed = false
        window.identifier = Self.identifier
        self.webView = WKWebView(frame: .zero, configuration: configuration)
        self.proxyURL = proxyURL
        self.insecureTLS = insecureTLS
        self.userInitiated = userInitiated
        super.init(window: window)

        if !userAgent.isEmpty {
            webView.customUserAgent = userAgent
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        buildContent()
        window.delegate = self
        window.center()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildContent() {
        guard let window else { return }
        let barHeight: CGFloat = 36
        let root = NSView(frame: NSRect(origin: .zero, size: window.contentLayoutRect.size))

        topBar.frame = NSRect(x: 0, y: root.bounds.height - barHeight,
                              width: root.bounds.width, height: barHeight)
        topBar.autoresizingMask = [.width, .minYMargin]
        topBar.material = .headerView
        topBar.blendingMode = .withinWindow
        topBar.state = .active

        backButton.frame = NSRect(x: 8, y: 6, width: 28, height: 24)
        backButton.isBordered = false
        backButton.focusRingType = .none
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.toolTip = "Retour"
        if let image = NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Retour") {
            backButton.image = image
            backButton.imagePosition = .imageOnly
        } else {
            backButton.title = "‹"
        }
        topBar.addSubview(backButton)

        reloadButton.frame = NSRect(x: 38, y: 6, width: 28, height: 24)
        reloadButton.isBordered = false
        reloadButton.focusRingType = .none
        reloadButton.target = self
        reloadButton.action = #selector(reload)
        reloadButton.toolTip = "Recharger"
        if let image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Recharger") {
            reloadButton.image = image
            reloadButton.imagePosition = .imageOnly
        } else {
            reloadButton.title = "⟳"
        }
        topBar.addSubview(reloadButton)

        hostLabel.frame = NSRect(x: 74, y: 8, width: root.bounds.width - 74 - 32, height: 20)
        hostLabel.autoresizingMask = [.width]
        hostLabel.font = .systemFont(ofSize: 11)
        hostLabel.textColor = .secondaryLabelColor
        hostLabel.lineBreakMode = .byTruncatingTail
        hostLabel.maximumNumberOfLines = 1
        topBar.addSubview(hostLabel)

        spinner.frame = NSRect(x: root.bounds.width - 24, y: 11, width: 14, height: 14)
        spinner.autoresizingMask = [.minXMargin]
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        topBar.addSubview(spinner)

        separator.frame = NSRect(x: 0, y: 0, width: root.bounds.width, height: 1)
        separator.autoresizingMask = [.width]
        separator.boxType = .separator
        topBar.addSubview(separator)

        webView.frame = NSRect(x: 0, y: 0, width: root.bounds.width,
                               height: root.bounds.height - barHeight)
        webView.autoresizingMask = [.width, .height]
        root.addSubview(webView)
        root.addSubview(topBar)
        window.contentView = root
        refreshChrome()
    }

    func show() {
        // A scripted pop-up appears without becoming key, so it cannot steal
        // the keyboard while it loads. A user-clicked link takes focus at commit.
        window?.orderFrontRegardless()
    }

    @objc private func goBack() {
        webView.goBack()
    }

    @objc private func reload() {
        webView.reload()
    }

    private func refreshChrome() {
        backButton.isEnabled = webView.canGoBack
        let host = webView.url?.host ?? ""
        hostLabel.stringValue = host.isEmpty ? "Pop-up" : host
        hostLabel.toolTip = webView.url?.absoluteString ?? "Pop-up Take It"
        window?.representedURL = webView.url
    }

    private func updateTitle() {
        let title = webView.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        window?.title = title.isEmpty ? "Pop-up — Take It" : "\(title) — Take It"
    }

    private func setLoading(_ loading: Bool) {
        if loading {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
    }

    private func isCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        // WKError.frameLoadInterruptedByPolicyChange, raised after a cancelled media load.
        return nsError.domain == "WebKitErrorDomain" && nsError.code == 102
    }

    private func noteMedia(_ url: URL) {
        let name = url.lastPathComponent
        hostLabel.stringValue = name.isEmpty ? "Média ajouté à la liste" : "Média ajouté — \(name)"
        hostLabel.toolTip = url.absoluteString
        window?.title = "Média ajouté — Take It"
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        didFinishLoading = false
        setLoading(true)
        refreshChrome()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        refreshChrome()
        let scheme = webView.url?.scheme?.lowercased() ?? ""
        if userInitiated, scheme == "http" || scheme == "https" {
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(webView)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didFinishLoading = true
        setLoading(false)
        refreshChrome()
        updateTitle()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        didFinishLoading = false
        setLoading(false)
        guard !isCancellation(error) else { return }
        hostLabel.stringValue = "Échec du chargement"
        hostLabel.toolTip = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        didFinishLoading = false
        setLoading(false)
        guard !isCancellation(error) else { return }
        hostLabel.stringValue = "Échec du chargement"
        hostLabel.toolTip = error.localizedDescription
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url,
              navigationAction.targetFrame?.isMainFrame ?? true,
              EngineHint.kind(of: url.absoluteString) != .unknown else {
            decisionHandler(.allow)
            return
        }
        noteMedia(url)
        onMedia?(url.absoluteString, webView.url?.absoluteString)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let mime = navigationResponse.response.mimeType?.lowercased() ?? ""
        let isMedia = mime.hasPrefix("video/") || mime.hasPrefix("audio/")
            || mime == "application/vnd.apple.mpegurl" || mime == "application/dash+xml"
        if navigationResponse.isForMainFrame,
           isMedia,
           let url = navigationResponse.response.url {
            noteMedia(url)
            onMedia?(url.absoluteString, webView.url?.absoluteString)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        PopupPolicy.handle(webView: webView,
                           configuration: configuration,
                           navigationAction: navigationAction) { [weak self] configuration, request, opener, userInitiated in
            self?.onPopup?(configuration, request, opener, userInitiated)
        }
    }

    func webViewDidClose(_ webView: WKWebView) {
        close()
    }

    func windowWillClose(_ notification: Notification) {
        guard !closed else { return }
        closed = true
        onPopup = nil
        onMedia = nil
        let closeHandler = onClose
        onClose = nil
        closeHandler?()
    }

    // MARK: Authentication

    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        WebAuthentication.handle(challenge, in: webView,
                                 proxyURL: proxyURL,
                                 insecureTLS: insecureTLS,
                                 completionHandler: completionHandler)
    }

    // MARK: JavaScript dialogs

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        WebDialogs.alert(message: message, in: webView, completion: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        WebDialogs.confirm(message: message, in: webView, completion: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        WebDialogs.prompt(prompt, defaultText: defaultText, in: webView, completion: completionHandler)
    }
}
