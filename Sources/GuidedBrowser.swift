import Foundation
import AppKit
import Network
import QuartzCore
import WebKit

// MARK: - JavaScript sniffer

enum MediaSniffer {
    static let script = #"""
    (function () {
      if (window.__takeit) return;

      var MEDIA = /\.(m3u8|mpd|mp4|m4v|webm|mkv|mov|flv|mp3|m4a|aac|ogg|opus|wav|flac)(\?|#|$)/i;
      var HINT = /(videoplayback|master\.m3u8|playlist\.m3u8|manifest\.mpd|\/hls\/|\/dash\/)/i;
      // Ad and tracker hosts: their "media" is never the user's target.
      var IGNORED = /(^|\.)(adnxs\.com|doubleclick\.net|googlesyndication\.com|googleadservices\.com|2mdn\.net|scorecardresearch\.com|amazon-adsystem\.com|adform\.net|adsrvr\.org|pubmatic\.com|rubiconproject\.com|criteo\.(com|net)|taboola\.com|outbrain\.com|teads\.tv|smartadserver\.com|casalemedia\.com|openx\.net|33across\.com|yieldmo\.com|sharethrough\.com|moatads\.com|serving-sys\.com|tremorhub\.com|spotxchange\.com)$/i;
      var state = window.__takeit = { seen: {}, muted: false, timer: null, media: [] };

      function looksMedia(url) {
        if (!url) return false;
        if (MEDIA.test(url)) return true;
        if (HINT.test(url)) return true;
        if (/[?&](mime|format|type)=/i.test(url) && /(video|audio|m3u8|mpd|mp4|webm)/i.test(url)) return true;
        return false;
      }

      function post(url, kind, extra) {
        try {
          if (!url) return;
          if (/^blob:/i.test(url) || /^data:/i.test(url)) return;
          var abs = new URL(url, location.href).href;
          if (!/^https?:/i.test(abs)) return;
          if (IGNORED.test(new URL(abs).hostname)) return;
          var key = kind + '|' + abs;
          if (state.seen[key]) return;
          state.seen[key] = true;
          if (state.media.indexOf(abs) < 0) {
            state.media.unshift(abs);
            if (state.media.length > 80) state.media.pop();
          }
          window.webkit.messageHandlers.takeit.postMessage({
            url: abs,
            kind: kind,
            page: location.href,
            pageTitle: document.title,
            extra: extra || {}
          });
        } catch (e) {}
      }

      function consider(url, kind) {
        if (looksMedia(url)) post(url, kind);
      }

      // Always report a media element's real source, extension or not.
      function considerElement(url, tag) {
        if (!url) return;
        try {
          var abs = new URL(url, location.href);
          // An empty src attribute resolves to the page itself: not a media.
          if (abs.href === location.href) return;
          post(abs.href, 'element', { tag: tag });
        } catch (e) {}
      }

      function scan() {
        try {
          if (state.muted) { applyMute(); broadcastMute(true); }
          document.querySelectorAll('video, audio').forEach(function (el) {
            if (el.currentSrc) considerElement(el.currentSrc, el.tagName);
            if (el.src) considerElement(el.src, el.tagName);
            el.querySelectorAll('source').forEach(function (s) {
              if (s.src) considerElement(s.src, 'SOURCE');
            });
          });
          document.querySelectorAll('a[href]').forEach(function (a) { consider(a.href, 'link'); });
          performance.getEntriesByType('resource').forEach(function (e) { consider(e.name, 'network'); });
        } catch (e) {}
        scanImages();
      }

      // ---- Images: the export panel lists every picture of the page ----

      var IMAGE_EXT = /\.(png|jpe?g|gif|webp|avif|bmp|svg|ico|tiff?)(\?|#|$)/i;
      var imageSeen = {};

      // A srcset lists candidates; keep the widest one (the original picture).
      function bestFromSrcset(value) {
        if (!value) return '';
        var best = '';
        var bestScore = -1;
        value.split(',').forEach(function (part) {
          var bits = part.trim().split(/\s+/);
          if (!bits.length || !bits[0]) return;
          var descriptor = bits[1] || '';
          var score = 1;
          if (/^\d+(\.\d+)?w$/.test(descriptor)) score = parseFloat(descriptor);
          else if (/^\d+(\.\d+)?x$/.test(descriptor)) score = parseFloat(descriptor) * 1000;
          if (score > bestScore) { bestScore = score; best = bits[0]; }
        });
        return best;
      }

      function urlFromCSS(value) {
        if (!value) return '';
        var match = /url\(["']?([^"')]+)["']?\)/.exec(value);
        return match ? match[1] : '';
      }

      function addImage(raw, extra) {
        if (!raw) return;
        try {
          var abs = new URL(raw, location.href);
          if (!/^https?:$/i.test(abs.protocol)) return;
          if (IGNORED.test(abs.hostname)) return;
          if (imageSeen[abs.href]) return;
          imageSeen[abs.href] = true;
          window.webkit.messageHandlers.takeitimages.postMessage({
            url: abs.href,
            page: location.href,
            pageTitle: document.title,
            width: (extra && extra.width) || 0,
            height: (extra && extra.height) || 0,
            alt: (extra && extra.alt) || ''
          });
        } catch (e) {}
      }

      function scanImages() {
        try {
          document.querySelectorAll('img').forEach(function (img) {
            var info = {
              width: img.naturalWidth || 0,
              height: img.naturalHeight || 0,
              alt: img.alt || ''
            };
            if (img.currentSrc) addImage(img.currentSrc, info);
            addImage(img.getAttribute('src'), info);
            addImage(bestFromSrcset(img.getAttribute('srcset')), info);
            ['data-src', 'data-original', 'data-lazy-src', 'data-lazy', 'data-image', 'data-echo']
              .forEach(function (name) { addImage(img.getAttribute(name), info); });
            addImage(bestFromSrcset(img.getAttribute('data-srcset')), info);
          });
          document.querySelectorAll('source[srcset]').forEach(function (source) {
            addImage(bestFromSrcset(source.getAttribute('srcset')), {});
          });
          document.querySelectorAll('a[href]').forEach(function (link) {
            if (IMAGE_EXT.test(link.getAttribute('href') || '')) {
              addImage(link.getAttribute('href'), { alt: link.getAttribute('title') || '' });
            }
          });
          document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"], link[rel="image_src"]')
            .forEach(function (link) { addImage(link.getAttribute('href'), {}); });
          document.querySelectorAll('meta[property="og:image"], meta[property="og:image:secure_url"], meta[name="twitter:image"]')
            .forEach(function (meta) { addImage(meta.getAttribute('content'), {}); });
          // Pictures set in an inline style are cheap to read, unlike a
          // getComputedStyle pass over every element of the page.
          document.querySelectorAll('[style]').forEach(function (element) {
            addImage(urlFromCSS(element.style.backgroundImage), {});
          });
          document.querySelectorAll('[data-bg], [data-background], [data-background-image]')
            .forEach(function (element) {
              addImage(element.getAttribute('data-bg')
                || element.getAttribute('data-background')
                || element.getAttribute('data-background-image'), {});
            });
        } catch (e) {}
      }

      // Page sound: the header's speaker button mutes every media element,
      // including the ones the page adds after the click. Cross-origin frames
      // cannot be reached directly, so the state is forwarded with postMessage.
      function applyMute() {
        document.querySelectorAll('video, audio').forEach(function (el) {
          if (state.muted) el.muted = true;
        });
      }

      function broadcastMute(value) {
        try {
          document.querySelectorAll('iframe, frame').forEach(function (frame) {
            try {
              if (frame.contentWindow) {
                frame.contentWindow.postMessage({ __takeitMute: value }, '*');
              }
            } catch (e) {}
          });
        } catch (e) {}
      }

      state.setMuted = function (value) {
        state.muted = !!value;
        document.querySelectorAll('video, audio').forEach(function (el) {
          el.muted = state.muted;
        });
        broadcastMute(state.muted);
        if (!state.muted && state.muteObserver) {
          state.muteObserver.disconnect();
          state.muteObserver = null;
        }
        if (state.muted && !state.muteObserver) {
          try {
            state.muteObserver = new MutationObserver(function () {
              if (!state.muted) return;
              applyMute();
              broadcastMute(true);
            });
            state.muteObserver.observe(document.documentElement,
                                       { childList: true, subtree: true });
          } catch (e) {}
        }
      };

      window.addEventListener('message', function (event) {
        var data = event.data;
        if (!data || typeof data.__takeitMute !== 'boolean') return;
        state.setMuted(data.__takeitMute);
      });

      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function () {
          try {
            var arg = arguments[0];
            consider(typeof arg === 'string' ? arg : (arg && arg.url), 'fetch');
          } catch (e) {}
          return originalFetch.apply(this, arguments);
        };
      }

      var originalOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        try { consider(url, 'xhr'); } catch (e) {}
        return originalOpen.apply(this, arguments);
      };

      try {
        var descriptor = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
        if (descriptor && descriptor.set) {
          Object.defineProperty(HTMLMediaElement.prototype, 'src', {
            configurable: true,
            get: descriptor.get,
            set: function (value) {
              try {
                if (value) post(new URL(value, location.href).href, 'element', { tag: this.tagName });
              } catch (e) {}
              return descriptor.set.call(this, value);
            }
          });
        }
      } catch (e) {}

      try {
        var setAttribute = Element.prototype.setAttribute;
        Element.prototype.setAttribute = function (name, value) {
          if ((name === 'src' || name === 'href') && value) {
            try {
              if (/^video$|^audio$|^source$/i.test(this.tagName)) {
                post(new URL(value, location.href).href, 'element', { tag: this.tagName });
              } else if (/^img$/i.test(this.tagName)) {
                addImage(value, { alt: this.alt || '' });
              } else {
                consider(value, 'element');
              }
            } catch (e) {}
          }
          return setAttribute.apply(this, arguments);
        };
      } catch (e) {}

      try {
        new MutationObserver(function () {
          clearTimeout(state.timer);
          state.timer = setTimeout(scan, 350);
        }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src', 'href'] });
      } catch (e) {}

      setInterval(scan, 2000);
      scan();
    })();
    """#
}

// MARK: - Browser model

/// What was just put in the download queue, so the window can confirm it.
enum QueueNotice {
    case media(name: String)
    case page(title: String)
}

final class BrowserModel: NSObject {
    var onChange: (() -> Void)?
    /// Called when the page's picture list changes, without touching media state.
    var onImagesChange: (() -> Void)?
    /// Creates a real pop-up window; nil means the pop-up is blocked.
    var popupHandler: PopupFactory?
    /// Called after a media (or page) was successfully put in the queue.
    var onQueued: ((QueueNotice) -> Void)?

    private(set) var address = ""
    private(set) var pageTitle = ""
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var candidates: [MediaCandidate] = []
    private(set) var images: [PageImage] = []
    private(set) var statusNote = ""
    /// The page sound is muted in the web content, not paused.
    private(set) var isMuted = false

    weak var webView: WKWebView?
    private let store = DownloadStore.shared
    /// WebKit sometimes publishes the document title after `didFinish`;
    /// observing it keeps the page title (and the download file name) current.
    private var titleObservation: NSKeyValueObservation?

    func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // Scripted `window.open` must reach our delegate so the preference can decide.
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let controller = WKUserContentController()
        controller.add(self, name: "takeit")
        controller.add(self, name: "takeitimages")
        controller.addUserScript(WKUserScript(source: MediaSniffer.script,
                                              injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
        configuration.userContentController = controller

        if #available(macOS 14.0, *) {
            if let proxy = Self.parseProxy(store.settings.proxyURL) {
                let endpoint = nw_endpoint_create_host(proxy.host, String(proxy.port))
                let raw: nw_proxy_config_t? = proxy.socks
                    ? nw_proxy_config_create_socksv5(endpoint)
                    : nw_proxy_config_create_http_connect(endpoint, nil)
                configuration.websiteDataStore.proxyConfigurations = raw.map { [ProxyConfiguration(_nw: $0)] } ?? []
            } else {
                // Disabling the proxy in Settings must also clear the web view's data store.
                configuration.websiteDataStore.proxyConfigurations = []
            }
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] webView, _ in
            DispatchQueue.main.async {
                guard let self, self.webView === webView else { return }
                let title = webView.title ?? ""
                guard !title.isEmpty, title != self.pageTitle else { return }
                self.pageTitle = title
                self.notify()
            }
        }
        if !store.settings.userAgent.isEmpty {
            webView.customUserAgent = store.settings.userAgent
        }
        self.webView = webView
        return webView
    }

    func loadStartPage() {
        let html = """
        <html><head><meta charset="utf-8">
        <style>
          :root { color-scheme: light; }
          body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; margin: 0; height: 100vh;
                 display: flex; align-items: center; justify-content: center; background: #F7F3EB; color: #17262C; }
          .card { max-width: 520px; padding: 36px; text-align: center; }
          h1 { font-size: 26px; margin: 0 0 10px; color: #17262C; }
          p { color: #5E6E71; line-height: 1.5; font-size: 14px; margin: 8px 0; }
          .hint { margin-top: 22px; padding: 14px 16px; border: 1px solid #E5DCCB; border-radius: 10px;
                  background: #FCFAF5; text-align: left; font-size: 13px; }
          code { background: #EFE7D8; color: #17262C; padding: 2px 5px; border-radius: 4px; }
          b { color: #17262C; }
        </style></head>
        <body><div class="card">
          <h1>Navigateur guidé</h1>
          <p>Colle l'adresse d'une page dans la barre ci-dessus, ouvre-la, connecte-toi, résous le captcha…</p>
          <div class="hint">
            <p>1. Lance la lecture du média dans la page.</p>
            <p>2. Les flux détectés (HLS, DASH, MP4, audio) apparaissent à droite.</p>
            <p>Les pop-ups s'ouvrent dans une fenêtre Take It ; le blocage se règle dans Réglages → Extraction guidée.</p>
            <p>Les cookies de cette session sont transmis au téléchargement.</p>
          </div>
        </div></body></html>
        """
        webView?.loadHTMLString(html, baseURL: nil)
        address = ""
        pageTitle = "Navigateur guidé"
        notify()
    }

    func load(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), url.host != nil else {
            statusNote = "URL invalide"
            notify()
            return
        }
        address = url.absoluteString
        webView?.load(URLRequest(url: url))
        notify()
    }

    func reload() { webView?.reload() }
    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func addCurrentPage() {
        guard let webView, let pageURL = webView.url?.absoluteString else { return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            let header = CookieJar.header(for: pageURL, cookies: cookies)
            DispatchQueue.main.async {
                guard let self else { return }
                let id = self.store.enqueue(url: pageURL,
                                            pageURL: pageURL,
                                            pageTitle: self.pageTitle,
                                            cookie: header.isEmpty ? nil : header,
                                            userAgent: self.store.settings.userAgent)
                self.statusNote = id == nil ? "Cette page n'a pas pu être ajoutée." : "Page ajoutée à la file."
                if id != nil {
                    let detail = self.pageTitle.isEmpty
                        ? (URL(string: pageURL)?.host ?? pageURL)
                        : self.pageTitle
                    self.onQueued?(.page(title: detail))
                }
                self.notify()
            }
        }
    }

    func download(_ candidate: MediaCandidate) {
        guard let webView else { return }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
            let header = CookieJar.header(for: candidate.url, cookies: cookies)
            DispatchQueue.main.async {
                guard let self else { return }
                let id = self.store.enqueue(url: candidate.url,
                                            pageURL: candidate.page,
                                            pageTitle: candidate.pageTitle,
                                            referer: candidate.page,
                                            cookie: header.isEmpty ? nil : header,
                                            userAgent: self.store.settings.userAgent)
                self.statusNote = id == nil
                    ? "Ce média n'a pas pu être ajouté à la file."
                    : "Ajouté à la file : \(candidate.fileName)"
                if id != nil { self.onQueued?(.media(name: candidate.fileName)) }
                self.notify()
            }
        }
    }

    func copyLink(_ candidate: MediaCandidate) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(candidate.url, forType: .string)
        statusNote = "Lien copié."
        notify()
    }

    /// A media reported from an iframe carries that frame's title: the guided
    /// page's own title is the one that names the download.
    static func preferredPageTitle(main: String?, frame: String?) -> String? {
        if let main = main?.trimmingCharacters(in: .whitespacesAndNewlines), !main.isEmpty {
            return main
        }
        if let frame = frame?.trimmingCharacters(in: .whitespacesAndNewlines), !frame.isEmpty {
            return frame
        }
        return nil
    }

    @discardableResult
    func addCandidate(url rawURL: String, kind: String, page: String?, pageTitle: String? = nil, note: String?) -> Bool {
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        if candidates.contains(where: { $0.url == url.absoluteString }) {
            return false
        }
        candidates.insert(MediaCandidate(url: url.absoluteString,
                                         kind: kind,
                                         page: page ?? webView?.url?.absoluteString,
                                         pageTitle: Self.preferredPageTitle(main: webView?.title, frame: pageTitle),
                                         note: note),
                          at: 0)
        notify()
        return true
    }

    func clearCandidates() {
        candidates.removeAll()
        statusNote = "Liste vidée."
        notify()
    }

    func noteBlockedPopup(_ rawURL: String?, page: String? = nil) {
        let name = rawURL.flatMap { value -> String? in
            guard let url = URL(string: value),
                  url.scheme?.lowercased().hasPrefix("http") == true else { return nil }
            let last = url.lastPathComponent
            return last.isEmpty ? nil : last
        }
        statusNote = name.map { "Pop-up bloqué : \($0). Autorise les pop-ups dans Réglages → Extraction guidée." }
            ?? "Pop-up bloqué. Autorise les pop-ups dans Réglages → Extraction guidée."
        if let rawURL, EngineHint.kind(of: rawURL) != .unknown {
            let added = addCandidate(url: rawURL, kind: "popup", page: page ?? webView?.url?.absoluteString, note: "pop-up bloqué")
            if !added { notify() }
        } else {
            notify()
        }
    }

    func notePopupLimit() {
        statusNote = "Limite de \(PopupWindowController.maximum) pop-ups atteinte. Ferme une fenêtre pop-up pour en ouvrir une autre."
        notify()
    }

    func addPopupMedia(url: String, page: String?, pageTitle: String?) {
        statusNote = "Média de la pop-up ajouté à la liste."
        let added = addCandidate(url: url, kind: "popup", page: page, pageTitle: pageTitle, note: nil)
        if !added { notify() }
    }

    /// Bumped on every main-frame navigation, so the export panel can tell a
    /// reloaded page from later pictures on the same page.
    private(set) var imageEpoch = 0

    /// Stable identity of the current document for the picture panel.
    var imagePageKey: String { "page-\(imageEpoch)" }

    func clearImages() {
        imageEpoch += 1
        guard !images.isEmpty else { return }
        images.removeAll()
        onImagesChange?()
    }

    /// A page can advertise hundreds of pictures; the list is capped like the
    /// media candidates so a gallery page cannot grow without bound.
    static let maximumImages = 400

    @discardableResult
    func addImage(url rawURL: String,
                  page: String?,
                  width: Int,
                  height: Int,
                  alt: String?) -> Bool {
        guard let url = URL(string: rawURL),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              !url.absoluteString.isEmpty else { return false }
        let absolute = url.absoluteString
        guard !images.contains(where: { $0.url == absolute }) else { return false }
        images.insert(PageImage(url: absolute,
                                page: page ?? webView?.url?.absoluteString,
                                width: max(0, width),
                                height: max(0, height),
                                alt: alt?.trimmingCharacters(in: .whitespacesAndNewlines)),
                      at: 0)
        if images.count > Self.maximumImages {
            images.removeLast(images.count - Self.maximumImages)
        }
        onImagesChange?()
        return true
    }

    func clearSession() {
        let dataStore = WKWebsiteDataStore.default()
        dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) { [weak self] in
            DispatchQueue.main.async {
                self?.statusNote = "Session du navigateur effacée (cookies, cache, stockage)."
                self?.notify()
            }
        }
    }

    func setStatusNote(_ note: String) {
        statusNote = note
        notify()
    }

    /// Mutes or restores the page's sound without pausing playback.
    func setMuted(_ muted: Bool) {
        guard isMuted != muted else { return }
        isMuted = muted
        applyMuteState()
        notify()
    }

    private func applyMuteState() {
        webView?.evaluateJavaScript(
            "window.__takeit && window.__takeit.setMuted(\(isMuted ? "true" : "false"));",
            completionHandler: nil)
    }

    private func notify() {
        onChange?()
    }

    struct ProxyInfo {
        let host: String
        let port: Int
        let socks: Bool
    }

    static func parseProxy(_ raw: String) -> ProxyInfo? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        let withScheme = text.contains("://") ? text : "http://\(text)"
        guard let components = URLComponents(string: withScheme), let host = components.host else { return nil }
        let scheme = components.scheme?.lowercased() ?? "http"
        let port = components.port ?? (scheme.hasPrefix("socks") ? 1080 : 8080)
        return ProxyInfo(host: host, port: port, socks: scheme.hasPrefix("socks"))
    }
}

extension BrowserModel: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        if message.name == "takeitimages" {
            guard let body = message.body as? [String: Any],
                  let rawURL = body["url"] as? String, !rawURL.isEmpty else { return }
            addImage(url: rawURL,
                     page: body["page"] as? String,
                     width: (body["width"] as? NSNumber)?.intValue ?? 0,
                     height: (body["height"] as? NSNumber)?.intValue ?? 0,
                     alt: body["alt"] as? String)
            return
        }
        guard message.name == "takeit", let body = message.body as? [String: Any] else { return }
        let kind = body["kind"] as? String ?? "network"
        let rawURL = body["url"] as? String ?? ""
        let page = body["page"] as? String
        let pageTitle = body["pageTitle"] as? String
        let note = (body["extra"] as? [String: Any])?["text"] as? String

        if rawURL.isEmpty { return }
        addCandidate(url: rawURL, kind: kind, page: page, pageTitle: pageTitle, note: note)
    }
}

extension BrowserModel: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        progress = 0.15
        // The picture panel follows the page: a new document starts with none.
        clearImages()
        notify()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        progress = 0.6
        if isMuted { applyMuteState() }
        notify()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        progress = 1
        if let current = webView.url, current.scheme != "about" {
            address = current.absoluteString
        }
        pageTitle = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        webView.evaluateJavaScript("window.__takeit && window.__takeit.scan && window.__takeit.scan();")
        if isMuted { applyMuteState() }
        notify()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        statusNote = error.localizedDescription
        notify()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        statusNote = error.localizedDescription
        notify()
    }

    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        WebAuthentication.handle(challenge, in: webView,
                                 proxyURL: store.settings.proxyURL,
                                 insecureTLS: store.settings.insecureTLS,
                                 completionHandler: completionHandler)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url,
           navigationAction.navigationType == .linkActivated,
           EngineHint.kind(of: url.absoluteString) != .unknown {
            addCandidate(url: url.absoluteString, kind: "navigation", page: webView.url?.absoluteString, note: nil)
            statusNote = "Lien média intercepté et ajouté à la liste."
            notify()
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.canShowMIMEType == false,
           let url = navigationResponse.response.url {
            addCandidate(url: url.absoluteString, kind: "navigation", page: webView.url?.absoluteString, note: nil)
        }
        decisionHandler(.allow)
    }
}

extension BrowserModel: WKUIDelegate {
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        return PopupPolicy.handle(webView: webView,
                                  configuration: configuration,
                                  navigationAction: navigationAction,
                                  open: popupHandler)
    }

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

// MARK: - Cookie helpers

enum CookieJar {
    static func header(for urlString: String, cookies: [HTTPCookie]) -> String {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return "" }
        let path = url.path.isEmpty ? "/" : url.path
        let secure = url.scheme?.lowercased() == "https"
        let now = Date()
        var selected: [String: HTTPCookie] = [:]
        for cookie in cookies {
            let domain = cookie.domain.lowercased().hasPrefix(".")
                ? String(cookie.domain.lowercased().dropFirst())
                : cookie.domain.lowercased()
            guard host == domain || host.hasSuffix("." + domain) else { continue }
            if cookie.isSecure && !secure { continue }
            guard matches(path: path, cookiePath: cookie.path) else { continue }
            if let expires = cookie.expiresDate, expires <= now { continue }
            if let existing = selected[cookie.name], existing.path.count >= cookie.path.count { continue }
            selected[cookie.name] = cookie
        }
        return selected.values
            .sorted { $0.name < $1.name }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    /// RFC 6265 path match: same path, or a prefix ending on a path boundary.
    static func matches(path: String, cookiePath: String) -> Bool {
        guard !cookiePath.isEmpty else { return true }
        if path == cookiePath { return true }
        guard path.hasPrefix(cookiePath) else { return false }
        return cookiePath.hasSuffix("/") || path.dropFirst(cookiePath.count).first == "/"
    }
}

// MARK: - Window controller

final class GuidedBrowserController: NSObject, NSWindowDelegate {
    static let shared = GuidedBrowserController()

    private var window: NSWindow?
    /// The window used by the self-test to assert the chrome geometry.
    var windowForTesting: NSWindow? { window }
    private var model: BrowserModel?
    private var didLoadStartPage = false
    private var webView: WKWebView?
    private var popups: [PopupWindowController] = []
    private var imagesPanel: ImageBrowserPanelController?
    private var imagesBubble: BubbleWindow?
    private var downloadsBubble: BubbleWindow?
    private var activeBubbleAnchor: NSView?
    private var bubbleClickMonitor: Any?
    private var appResignObserver: NSObjectProtocol?
    private var sidebarAnimation: Timer?
    private var contentView: GuidedContentView?
    private var isClosing = false
    /// Smoke tests drive the pop-up policy through this override so they never
    /// rewrite the user's saved settings.
    var popupBlockingOverride: Bool?

    private let topBar = GuidedTopBar()
    private let statusBar = GuidedStatusBar()
    private let sidebar = GuidedSidebar()
    private let downloadsSidebar = GuidedSidebar(
        title: "Téléchargements",
        hintText: "Connecte-toi, résous le captcha, lance la lecture, puis choisis le média ici.")
    private var trafficLightBases: [NSWindow.ButtonType: NSRect] = [:]

    /// The native traffic lights sit 16.5 pt from the top and 16.5 pt from
    /// the left. Their frames are not a documented repositioning API: AppKit owns
    /// the titlebar layout and lays the buttons out again on resize/key
    /// changes, so the offset is reapplied from the base frames captured on
    /// first use.
    private func applyTrafficLightOffset() {
        guard let window else { return }
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type),
                  let titlebar = button.superview,
                  titlebar.bounds.height > 0 else { continue }
            let base = trafficLightBases[type] ?? button.frame
            trafficLightBases[type] = base
            var frame = base
            frame.origin.y -= GuidedChrome.trafficLightShift
            frame.origin.x += GuidedChrome.trafficLightLeftInset
                - GuidedChrome.trafficLightNativeLeft
            if button.frame != frame { button.frame = frame }
        }
    }

    func show(initialURL: String? = nil) {
        if window == nil {
            buildWindow()
        }
        if let initialURL {
            topBar.addressField.stringValue = initialURL
            model?.load(initialURL)
        } else if !didLoadStartPage {
            didLoadStartPage = true
            model?.loadStartPage()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
        applyTrafficLightOffset()
        DispatchQueue.main.async { [weak self] in self?.applyTrafficLightOffset() }
    }

    private func buildWindow() {
        isClosing = false
        let model = BrowserModel()
        self.model = model
        model.popupHandler = { [weak self] configuration, request, opener, userInitiated in
            self?.makePopup(configuration: configuration, request: request,
                            opener: opener, userInitiated: userInitiated)
        }
        model.onQueued = { [weak self] notice in
            switch notice {
            case .media(let name):
                LaunchToast.showDownloadStarted(in: self?.window, detail: name)
            case .page(let title):
                LaunchToast.showPageQueued(in: self?.window, detail: title)
            }
        }

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 800),
                              styleMask: [.titled, .closable, .miniaturizable,
                                          .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        window.title = "Extraction guidée — Take It"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = LauncherPalette.cream
        window.appearance = NSAppearance(named: .aqua)
        window.minSize = NSSize(width: 900, height: 560)
        // ARC owns this window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 1180, height: 800))
        window.center()
        window.delegate = self
        self.window = window

        let webView = model.makeWebView()
        self.webView = webView

        // Top bar
        topBar.backButton.target = self
        topBar.backButton.action = #selector(goBack)
        topBar.forwardButton.target = self
        topBar.forwardButton.action = #selector(goForward)
        topBar.reloadButton.target = self
        topBar.reloadButton.action = #selector(reload)
        topBar.addressField.target = self
        topBar.addressField.action = #selector(openAddress)
        topBar.settingsButton.target = self
        topBar.settingsButton.action = #selector(openSettings)
        topBar.pageButton.target = self
        topBar.pageButton.action = #selector(showBookmarks)
        topBar.muteButton.target = self
        topBar.muteButton.action = #selector(toggleMute)
        topBar.panelButton.target = self
        topBar.panelButton.action = #selector(toggleSidebar)
        topBar.imagesButton.target = self
        topBar.imagesButton.action = #selector(openImages)
        topBar.downloadButton.target = self
        topBar.downloadButton.action = #selector(openDownloads)

        // Candidate sidebar
        sidebar.onDownload = { [weak self] candidate in self?.model?.download(candidate) }
        sidebar.onCopy = { [weak self] candidate in self?.model?.copyLink(candidate) }
        sidebar.onClearSession = { [weak self] in self?.model?.clearSession() }
        sidebar.onClearList = { [weak self] in self?.model?.clearCandidates() }
        // The bubble shows the same detected media when the column is hidden.
        downloadsSidebar.onDownload = sidebar.onDownload
        downloadsSidebar.onCopy = sidebar.onCopy
        downloadsSidebar.onClearSession = sidebar.onClearSession
        downloadsSidebar.onClearList = sidebar.onClearList

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Frame-based layout: deterministic, independent of Auto Layout fitting sizes.
        let topBar = self.topBar
        let statusBar = self.statusBar
        let sidebar = self.sidebar
        let content = GuidedContentView(frame: NSRect(x: 0, y: 0, width: 1180, height: 800))
        content.wantsLayer = true
        content.layer?.backgroundColor = LauncherPalette.cream.cgColor
        content.autoresizingMask = [.width, .height]
        content.topBar = topBar
        content.statusBar = statusBar
        content.sidebar = sidebar
        content.divider = divider
        content.webView = webView
        content.addSubview(topBar)
        content.addSubview(webView)
        content.addSubview(divider)
        content.addSubview(sidebar)
        content.addSubview(statusBar)
        // The media column slides off the right edge: clip its off-window part.
        content.layer?.masksToBounds = true
        // `topBar` survives a window close; a new window starts with its
        // column visible, so the header must start at four icons again.
        content.isSidebarVisible = true
        content.sidebarProgress = 1
        topBar.setDownloadsReveal(0)
        window.contentView = content
        self.contentView = content
        content.needsLayout = true
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in self?.dismissBubbles() }

        model.onChange = { [weak self] in self?.refresh() }
        // Pictures arrive in bursts while the page loads: the panel coalesces them.
        model.onImagesChange = { [weak self] in
            self?.refreshImageBadge()
            self?.imagesPanel?.scheduleRefresh()
        }
        refresh()
        window.setContentSize(NSSize(width: 1180, height: 800))
        window.center()
    }

    private func refresh() {
        guard let model else { return }
        if topBar.addressField.currentEditor() == nil {
            topBar.addressField.stringValue = model.address
        }
        topBar.backButton.isEnabled = model.canGoBack
        topBar.forwardButton.isEnabled = model.canGoForward
        topBar.setMuted(model.isMuted)
        topBar.setPanelVisible(contentView?.isSidebarVisible ?? true)
        statusBar.label.stringValue = model.statusNote.isEmpty ? model.pageTitle : model.statusNote
        if model.isLoading {
            statusBar.spinner.startAnimation(nil)
        } else {
            statusBar.spinner.stopAnimation(nil)
        }
        sidebar.countLabel.stringValue = "\(model.candidates.count)"
        sidebar.candidates = model.candidates
        downloadsSidebar.countLabel.stringValue = "\(model.candidates.count)"
        downloadsSidebar.candidates = model.candidates
        let mediaCount = model.candidates.count
        topBar.setMediaCount(mediaCount)
        let mediaNoun = mediaCount > 1 ? "médias détectés" : "média détecté"
        topBar.downloadButton.toolTip = mediaCount == 0
            ? "Téléchargements détectés"
            : "Téléchargements — \(mediaCount) \(mediaNoun)"
        topBar.downloadButton.setAccessibilityLabel(mediaCount == 0
            ? "Téléchargements détectés"
            : "Téléchargements, \(mediaCount) \(mediaNoun)")
        refreshImageBadge()
    }

    /// The picture button carries its own count, even while the panel is closed.
    private func refreshImageBadge() {
        let count = model?.images.count ?? 0
        let button = topBar.imagesButton
        topBar.setImageCount(count)
        let noun = count > 1 ? "images détectées" : "image détectée"
        button.toolTip = count == 0
            ? "Images de la page (export)"
            : "Images de la page — \(count) \(noun)"
        button.setAccessibilityLabel(count == 0
            ? "Images de la page"
            : "Images de la page, \(count) \(noun)")
    }

    @objc private func goBack() { model?.goBack() }
    @objc private func goForward() { model?.goForward() }
    @objc private func reload() { model?.reload() }
    @objc private func openAddress() { model?.load(topBar.addressField.stringValue) }
    @objc private func addCurrentPage() { model?.addCurrentPage() }

    /// The book opens the saved links; it can also add or remove the current
    /// page without leaving the menu.
    @objc private func showBookmarks() {
        let menu = makeBookmarksMenu()
        let point = NSPoint(x: 0, y: topBar.pageButton.bounds.maxY + 4)
        menu.popUp(positioning: nil, at: point, in: topBar.pageButton)
    }

    private func makeBookmarksMenu() -> NSMenu {
        let menu = NSMenu()
        if let model,
           let url = model.webView?.url?.absoluteString, !url.isEmpty {
            let saved = BookmarkStore.shared.contains(url)
            let toggle = NSMenuItem(title: saved
                                        ? "Retirer cette page des favoris"
                                        : "Ajouter cette page aux favoris",
                                    action: #selector(toggleCurrentBookmark),
                                    keyEquivalent: "")
            toggle.target = self
            menu.addItem(toggle)
            let queue = NSMenuItem(title: "Ajouter la page à la file de téléchargement",
                                   action: #selector(addCurrentPage), keyEquivalent: "")
            queue.target = self
            menu.addItem(queue)
            menu.addItem(.separator())
        }
        let bookmarks = BookmarkStore.shared.items
        if bookmarks.isEmpty {
            let empty = NSMenuItem(title: "Aucun favori", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for bookmark in bookmarks {
                let item = NSMenuItem(title: bookmark.title.isEmpty ? bookmark.url : bookmark.title,
                                      action: #selector(openBookmark(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = bookmark.url
                item.toolTip = bookmark.url
                menu.addItem(item)
            }
        }
        return menu
    }

    func debugBookmarkMenuTitles() -> [String] {
        makeBookmarksMenu().items.filter { !$0.isSeparatorItem }.map(\.title)
    }

    @objc private func toggleCurrentBookmark() {
        guard let model,
              let url = model.webView?.url?.absoluteString, !url.isEmpty else { return }
        let saved = BookmarkStore.shared.toggle(url: url, title: model.pageTitle)
        model.setStatusNote(saved ? "Page ajoutée aux favoris." : "Page retirée des favoris.")
    }

    @objc private func openBookmark(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? String, !url.isEmpty else { return }
        topBar.addressField.stringValue = url
        model?.load(url)
    }

    @objc private func openSettings() {
        (NSApp.delegate as? AppDelegate)?.openSettings()
    }

    @objc private func toggleMute() {
        guard let model else { return }
        model.setMuted(!model.isMuted)
        topBar.setMuted(model.isMuted)
    }

    @objc private func toggleSidebar() {
        guard let contentView else { return }
        setSidebar(visible: !contentView.isSidebarVisible)
    }

    /// Hides or restores the media column. The column keeps its full width and
    /// slides off the window edge, while the header grows by one button.
    private func setSidebar(visible: Bool, animated: Bool = true) {
        guard let contentView else { return }
        dismissBubbles()
        contentView.isSidebarVisible = visible
        topBar.setPanelVisible(visible)
        let target: CGFloat = visible ? 1 : 0
        sidebarAnimation?.invalidate()
        sidebarAnimation = nil
        guard animated,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              abs(contentView.sidebarProgress - target) > 0.001 else {
            contentView.sidebarProgress = target
            topBar.setDownloadsReveal(1 - target)
            contentView.layoutSubtreeIfNeeded()
            return
        }
        let from = contentView.sidebarProgress
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self, let contentView = self.contentView else {
                timer.invalidate()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - started
            let t = min(1, elapsed / 0.24)
            let eased = 1 - (1 - t) * (1 - t) * (1 - t)
            let value = from + (target - from) * CGFloat(eased)
            contentView.sidebarProgress = value
            self.topBar.setDownloadsReveal(1 - value)
            contentView.layoutSubtreeIfNeeded()
            if t >= 1 {
                timer.invalidate()
                if self.sidebarAnimation === timer { self.sidebarAnimation = nil }
                contentView.sidebarProgress = target
                self.topBar.setDownloadsReveal(1 - target)
                contentView.layoutSubtreeIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        sidebarAnimation = timer
    }

    /// Opens the export panel listing every picture found in the page.
    @objc private func openImages() {
        if imagesPanel == nil {
            let controller = ImageBrowserPanelController()
            controller.imagesProvider = { [weak self] in self?.model?.images ?? [] }
            controller.pageProvider = { [weak self] in
                guard let model = self?.model else { return nil }
                // Only a navigation restarts the picture selection. The address
                // can settle after the first refresh (redirect, HTML base URL);
                // that must not reset the boxes the user just unchecked.
                return model.imagePageKey
            }
            controller.rescanHandler = { [weak self] in self?.rescanImages() }
            controller.cookiesProvider = { [weak self] completion in
                guard let webView = self?.webView else {
                    completion([])
                    return
                }
                webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                    completion(cookies)
                }
            }
            imagesPanel = controller
        }
        guard let panel = imagesPanel else { return }
        if imagesBubble?.isVisible == true {
            dismissBubble(imagesBubble)
            return
        }
        if imagesBubble == nil {
            let bubble = BubbleWindow(size: ImageBrowserPanelController.popoverSize)
            bubble.setContent(panel.view)
            imagesBubble = bubble
            panel.isPresented = { [weak self] in self?.imagesBubble?.isVisible == true }
        }
        panel.prepareForPopover()
        showBubble(imagesBubble, anchoredTo: topBar.imagesButton)
    }

    /// Detected media in a bubble when the media column is hidden.
    @objc private func openDownloads() {
        guard contentView?.isSidebarVisible == false else { return }
        if downloadsBubble?.isVisible == true {
            dismissBubble(downloadsBubble)
            return
        }
        if downloadsBubble == nil {
            downloadsBubble = BubbleWindow(size: NSSize(width: 360, height: 420))
        }
        guard let model, let bubble = downloadsBubble else { return }
        let size = NSSize(width: 360, height: 420)
        downloadsSidebar.frame = NSRect(origin: .zero, size: size)
        downloadsSidebar.candidates = model.candidates
        downloadsSidebar.countLabel.stringValue = "\(model.candidates.count)"
        downloadsSidebar.needsLayout = true
        bubble.setContent(downloadsSidebar)
        showBubble(bubble, anchoredTo: topBar.downloadButton)
    }

    private func showBubble(_ bubble: BubbleWindow?, anchoredTo anchor: NSView) {
        guard let bubble, let window else { return }
        dismissBubbles(except: bubble)
        activeBubbleAnchor = anchor
        bubble.show(below: anchor, in: window)
        installBubbleMonitor()
    }

    private func dismissBubble(_ bubble: BubbleWindow?) {
        guard let bubble else { return }
        bubble.dismiss()
        if imagesBubble?.isVisible != true && downloadsBubble?.isVisible != true {
            removeBubbleMonitor()
            activeBubbleAnchor = nil
        }
    }

    private func dismissBubbles(except keep: BubbleWindow? = nil) {
        if let imagesBubble, imagesBubble !== keep { imagesBubble.dismiss() }
        if let downloadsBubble, downloadsBubble !== keep { downloadsBubble.dismiss() }
        if imagesBubble?.isVisible != true && downloadsBubble?.isVisible != true {
            removeBubbleMonitor()
            activeBubbleAnchor = nil
        }
    }

    private func installBubbleMonitor() {
        guard bubbleClickMonitor == nil else { return }
        bubbleClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let bubble = self.visibleBubble() else {
                self?.removeBubbleMonitor()
                return event
            }
            if event.window === bubble { return event }
            if let anchor = self.activeBubbleAnchor,
               event.window === anchor.window,
               anchor.convert(anchor.bounds, to: nil).contains(event.locationInWindow) {
                // The anchor toggles its bubble: close it and consume the click
                // so the button action does not immediately reopen it.
                self.dismissBubbles()
                self.window?.makeKey()
                return nil
            }
            self.dismissBubbles()
            return event
        }
    }

    private func removeBubbleMonitor() {
        if let bubbleClickMonitor {
            NSEvent.removeMonitor(bubbleClickMonitor)
            self.bubbleClickMonitor = nil
        }
    }

    private func visibleBubble() -> BubbleWindow? {
        if let imagesBubble, imagesBubble.isVisible { return imagesBubble }
        if let downloadsBubble, downloadsBubble.isVisible { return downloadsBubble }
        return nil
    }

    /// Smoke access to the same panel the toolbar button opens.
    func debugOpenImages() {
        openImages()
    }

    private func rescanImages() {
        webView?.evaluateJavaScript("window.__takeit && window.__takeit.scan && window.__takeit.scan();",
                                   completionHandler: nil)
    }

    func windowDidResize(_ notification: Notification) {
        applyTrafficLightOffset()
        if imagesBubble?.isVisible == true || downloadsBubble?.isVisible == true {
            dismissBubbles()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        applyTrafficLightOffset()
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        model?.onChange = nil
        model?.onImagesChange = nil
        model?.popupHandler = nil
        model?.onQueued = nil
        sidebarAnimation?.invalidate()
        sidebarAnimation = nil
        dismissBubbles()
        imagesBubble = nil
        downloadsBubble = nil
        if let appResignObserver {
            NotificationCenter.default.removeObserver(appResignObserver)
            self.appResignObserver = nil
        }
        imagesPanel?.cancelPendingWork()
        imagesPanel = nil
        contentView = nil
        let allPopups = popups
        popups.removeAll()
        for popup in allPopups {
            popup.onPopup = nil
            popup.onMedia = nil
            popup.onClose = nil
            popup.close()
        }
        window = nil
        model = nil
        webView = nil
        // A reopened window must show the start page, not a blank web view.
        didLoadStartPage = false
    }

    // MARK: Pop-ups

    private func makePopup(configuration: WKWebViewConfiguration,
                           request: URLRequest,
                           opener: URL?,
                           userInitiated: Bool) -> WKWebView? {
        guard !isClosing else { return nil }
        let settings = DownloadStore.shared.settings
        // A media URL opened directly needs no window: put it in the list first,
        // even when pop-ups are blocked or the window limit is reached.
        if let url = request.url, EngineHint.kind(of: url.absoluteString) != .unknown {
            model?.addPopupMedia(url: url.absoluteString,
                                 page: opener?.absoluteString,
                                 pageTitle: model?.pageTitle)
            return nil
        }
        // A link the user clicked is navigation, not an unwanted pop-up.
        if !userInitiated && (popupBlockingOverride ?? settings.blockPopups) {
            model?.noteBlockedPopup(request.url?.absoluteString,
                                    page: opener?.absoluteString)
            return nil
        }
        guard popups.count < PopupWindowController.maximum else {
            model?.notePopupLimit()
            return nil
        }
        let popup = PopupWindowController(configuration: configuration,
                                          userAgent: settings.userAgent,
                                          userInitiated: userInitiated,
                                          proxyURL: settings.proxyURL,
                                          insecureTLS: settings.insecureTLS)
        popup.onPopup = { [weak self] configuration, request, opener, userInitiated in
            self?.makePopup(configuration: configuration, request: request,
                            opener: opener, userInitiated: userInitiated)
        }
        popup.onMedia = { [weak self, weak popup] mediaURL, page in
            self?.model?.addPopupMedia(url: mediaURL, page: page,
                                       pageTitle: popup?.webView.title)
        }
        popup.onClose = { [weak self, weak popup] in
            DispatchQueue.main.async {
                guard let self, let popup else { return }
                self.popups.removeAll { $0 === popup }
            }
        }
        popups.append(popup)
        popup.show()
        return popup.webView
    }

    // MARK: Diagnostics

    func debugLoad(html: String) {
        if window == nil { buildWindow() }
        model?.webView?.stopLoading()
        model?.webView?.loadHTMLString(html, baseURL: URL(string: "https://example.com"))
    }

    func debugCloseWindow() {
        window?.close()
    }

    func debugWindowVisible() -> Bool {
        window?.isVisible == true
    }

    func debugCandidates() -> [MediaCandidate] {
        model?.candidates ?? []
    }

    func debugAddCandidate(_ url: String) {
        model?.addCandidate(url: url, kind: "element", page: nil, note: nil)
    }

    func debugClearCandidates() {
        model?.clearCandidates()
    }

    func debugStatus() -> String {
        "muted=\(model?.isMuted ?? false) note=\(model?.statusNote ?? "")"
    }

    func debugSidebarVisible() -> Bool { contentView?.isSidebarVisible ?? true }

    func debugPageMuted() -> Bool { model?.isMuted == true }

    func debugClickMuteButton() { topBar.muteButton.performClick(nil) }

    func debugAddress() -> String { model?.address ?? "" }
    func debugTitle() -> String { model?.pageTitle ?? "" }

    func debugRun(_ script: String) {
        model?.webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    func debugEvaluate(_ script: String, completion: @escaping (Any?) -> Void) {
        model?.webView?.evaluateJavaScript(script) { value, _ in completion(value) }
    }

    func debugPopupCount() -> Int { popups.count }

    func debugPopupURL() -> String { popups.first?.webView.url?.absoluteString ?? "" }

    func debugPopupFinishedLoading() -> Bool { popups.first?.didFinishLoading == true }

    func debugPopupIsKey() -> Bool { popups.first?.window?.isKeyWindow == true }

    func debugPopupEvaluate(_ script: String, completion: @escaping (Any?) -> Void) {
        guard let popup = popups.first else {
            completion(nil)
            return
        }
        popup.webView.evaluateJavaScript(script) { value, _ in completion(value) }
    }

    /// Adds a media element from inside the pop-up page: the injected sniffer,
    /// not the test, must report it to the candidate list.
    func debugPopupInjectVideo() {
        popups.first?.webView.evaluateJavaScript("""
        (function () {
          var video = document.createElement('video');
          video.src = 'https://example.com/media/popup-test.mp4';
          document.body.appendChild(video);
        })();
        """, completionHandler: nil)
    }

    func debugHasCandidate(_ suffix: String) -> Bool {
        model?.candidates.contains { $0.url.hasSuffix(suffix) } ?? false
    }

    func debugPopupLoadMedia() {
        popups.first?.webView.load(URLRequest(url: URL(string: "https://example.com/media/direct-popup.mp4")!))
    }

    func debugClosePopups() {
        let allPopups = popups
        for popup in allPopups {
            popup.onPopup = nil
            popup.onMedia = nil
            popup.close()
        }
    }

    /// Observed on the real windows, not on the bookkeeping array: a pop-up
    /// that stayed on screen after its controller vanished still counts.
    func debugPopupVisibleCount() -> Int {
        NSApp.windows.filter {
            $0.identifier == PopupWindowController.identifier && $0.isVisible
        }.count
    }

    // MARK: Image panel diagnostics

    func debugImageCount() -> Int { model?.images.count ?? 0 }

    func debugImageURLs() -> [String] { model?.images.map(\.url) ?? [] }

    func debugClickImagesButton() { topBar.imagesButton.performClick(nil) }

    func debugImagesButtonBadge() -> Int { topBar.imageCount }

    func debugImagesCountVisible() -> Bool { !topBar.imagesCount.isHidden }

    func debugImagesButtonTooltip() -> String { topBar.imagesButton.toolTip ?? "" }

    func debugToastVisible() -> Bool { LaunchToast.visible(in: window) != nil }

    func debugToastTitle() -> String { LaunchToast.visible(in: window)?.titleText ?? "" }

    func debugClickFirstCandidateDownload() {
        guard sidebar.table.numberOfRows > 0,
              let row = sidebar.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? CandidateRowView else { return }
        row.debugClickDownload()
    }

    func debugCandidateDownloadVisible() -> Bool {
        guard sidebar.table.numberOfRows > 0,
              let row = sidebar.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? CandidateRowView else { return false }
        let frame = row.debugDownloadFrame
        guard frame.width > 1, frame.height > 1, row.bounds.contains(frame),
              let window = row.window else { return false }
        return row.debugDownloadHitTestable(in: window)
    }

    func debugImagesPopoverVisible() -> Bool { imagesBubble?.isVisible == true }

    func debugImagePopoverGeometry() -> String {
        guard let bubble = imagesBubble, let view = imagesPanel?.view else { return "none" }
        return "view=\(view.frame.integral) surface=\(bubble.contentView?.bounds.integral ?? .zero) window=\(bubble.frame.integral) visible=\(bubble.isVisible)"
    }

    /// The picture bubble fills its window (no NSPopover shadow margin) and is
    /// the key window, so its first click reaches a tile or a button.
    func debugImageBubbleIsClean() -> Bool {
        guard let bubble = imagesBubble, let view = imagesPanel?.view else { return false }
        return view.frame == NSRect(origin: .zero, size: ImageBrowserPanelController.popoverSize)
            && bubble.frame.size.height == ImageBrowserPanelController.popoverSize.height
                + BubbleWindow.arrowHeight
            && bubble.isKeyWindow
    }

    func debugClickDownloadButton() { topBar.downloadButton.performClick(nil) }

    func debugDownloadsBubbleVisible() -> Bool { downloadsBubble?.isVisible == true }

    func debugDownloadsCandidateCount() -> Int { downloadsSidebar.table.numberOfRows }

    func debugCloseDownloadsBubble() { dismissBubble(downloadsBubble) }

    func debugBookmarkCount() -> Int { BookmarkStore.shared.items.count }

    func debugClearBookmarks() { BookmarkStore.shared.removeAll() }

    /// Exercises the same store as the book menu, using the loaded page.
    func debugToggleCurrentBookmark() -> Bool? {
        guard let model,
              let url = model.webView?.url?.absoluteString, !url.isEmpty else { return nil }
        let saved = BookmarkStore.shared.toggle(url: url, title: model.pageTitle)
        model.setStatusNote(saved ? "Page ajoutée aux favoris." : "Page retirée des favoris.")
        return saved
    }

    func debugImageTileCount() -> Int { imagesPanel?.debugTileCount ?? 0 }

    func debugImageSelectedCount() -> Int { imagesPanel?.debugSelectedCount ?? 0 }

    func debugImageThumbnailCount() -> Int { imagesPanel?.debugThumbnailCount ?? 0 }

    func debugImageDownloadButtonTitle() -> String { imagesPanel?.debugDownloadButtonTitle ?? "" }

    func debugImageDownloadSummary() -> String { imagesPanel?.debugDownloadSummary ?? "" }

    func debugImageIsDownloading() -> Bool { imagesPanel?.debugIsDownloading ?? false }

    func debugToggleImageTile(_ suffix: String) { imagesPanel?.debugToggleTile(matching: suffix) }

    func debugSetImageDownloadDirectory(_ directory: URL) {
        imagesPanel?.debugSetDownloadDirectory(directory)
    }

    func debugClickImageDownload() { imagesPanel?.debugClickDownload() }

    func debugCloseImagesPopover() { dismissBubble(imagesBubble) }

    func debugCaptureImagesPanel(to path: String) -> Bool {
        imagesPanel?.debugCapture(to: path) == true
    }

    func debugMetrics() -> String {
        let windowFrame = window?.frame ?? .zero
        let contentFrame = window?.contentView?.frame ?? .zero
        let webFrame = webView?.frame ?? .zero
        let sideFrame = sidebar.frame
        let topFrame = topBar.frame
        let statusFrame = statusBar.frame
        let addressFrame = topBar.addressField.frame
        let labelFrame = statusBar.label.frame
        let rowWidth = sidebar.table.numberOfRows > 0
            ? (sidebar.table.view(atColumn: 0, row: 0, makeIfNecessary: false)?.frame.width ?? 0)
            : 0
        let scrollFrame = sidebar.scroll.frame
        let tableFrame = sidebar.table.frame
        let computed = sidebar.table.tableColumns.first?.width ?? 0
        return "WINDOW \(Int(windowFrame.width))x\(Int(windowFrame.height)) | CONTENT \(Int(contentFrame.width))x\(Int(contentFrame.height)) | TOP \(Int(topFrame.height)) ADDRESS \(Int(addressFrame.width)) | STATUS \(Int(statusFrame.height)) LABEL \(Int(labelFrame.width)) | WEB \(Int(webFrame.width))x\(Int(webFrame.height)) | SIDEBAR \(Int(sideFrame.width))x\(Int(sideFrame.height)) ROW \(Int(rowWidth)) SCROLL \(Int(scrollFrame.width)) TABLE \(Int(tableFrame.width)) COL \(Int(computed))"
    }

}

// MARK: - Guided chrome

/// The shared metrics of the guided window chrome. The header row is centered
/// on the native traffic lights; keeping the values here prevents the top bar,
/// the content and the window controller from drifting apart.
enum GuidedChrome {
    static let headerSpacing: CGFloat = 16
    static let topInset: CGFloat = 8.25
    static let controlHeight: CGFloat = 30.5
    static let buttonSize: CGFloat = 26
    static let buttonSpacing: CGFloat = 2
    static let rightButtonSpacing: CGFloat = 6
    static let leftIconPointSize: CGFloat = buttonSize / 2
    static let rightIconPointSize: CGFloat = buttonSize * 2 / 3
    static let searchTextSize: CGFloat = 20 * 2 / 3
    static let leftIconWeight: NSFont.Weight = .medium
    static let rightIconWeight: NSFont.Weight = .light
    static let groupPadding: CGFloat = 8
    static let badgeSize: CGFloat = 11
    static let addressIconSize: CGFloat = 18
    static let addressIconInset: CGFloat = 18
    static let addressFieldLeftInset: CGFloat = addressIconInset + addressIconSize + headerSpacing
    static let addressFieldRightInset: CGFloat = addressIconInset
    /// The back arrow sits alone after the search pill, closer to it than to
    /// the right icon group.
    static let addressBackGap: CGFloat = 6

    /// One line of the address font, used as the field height so the text is
    /// vertically centred inside the pill.
    static func addressTextHeight(for font: NSFont?) -> CGFloat {
        ceil(font?.boundingRectForFont.height ?? controlHeight)
    }
    static let bottomInset = headerSpacing
    static let topBarHeight: CGFloat = topInset + controlHeight + bottomInset
    // The native 14 pt lights sit at y=9 / x=9 in the 32 pt titlebar, spaced
    // 23 pt. The guided chrome places them 16.5 pt from the top and left;
    // the header containers start at half that top spacing (8.25) and are
    // centered on the lights: row 8.25-38.75, centre 23.5.
    static let trafficLightHeight: CGFloat = 14
    static let trafficLightNativeTop: CGFloat = 9
    static let trafficLightNativeLeft: CGFloat = 9
    static let trafficLightSpacing: CGFloat = 23
    static let trafficLightShift: CGFloat = 7.5
    static let trafficLightLeftInset: CGFloat = 16.5
    static let trafficLightTitlebarHeight: CGFloat = 32
}

/// A badge label that lets clicks fall through to the button underneath.
final class BadgeLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The rounded address/search pill of the guided header.
final class GuidedAddressPill: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private let icon = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = GuidedChrome.controlHeight / 2
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.62).cgColor
        layer?.borderWidth = 0
        layer?.borderColor = NSColor.clear.cgColor

        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        icon.contentTintColor = LauncherPalette.muted
        icon.imageScaling = .scaleProportionallyDown

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .left
        field.font = .systemFont(ofSize: GuidedChrome.searchTextSize)
        field.textColor = LauncherPalette.ink
        field.lineBreakMode = .byTruncatingTail
        field.delegate = self

        addSubview(icon)
        addSubview(field)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let iconSize = GuidedChrome.addressIconSize
        icon.frame = NSRect(x: GuidedChrome.addressIconInset,
                            y: (bounds.height - iconSize) / 2,
                            width: iconSize, height: iconSize)
        // Keep the text left-aligned after the icon, as originally, and only
        // centre it vertically: a height matching the font keeps the single
        // line in the middle of the pill.
        let textHeight = GuidedChrome.addressTextHeight(for: field.font)
        let fieldWidth = max(0, bounds.width - GuidedChrome.addressFieldLeftInset
                                - GuidedChrome.addressFieldRightInset)
        field.frame = NSRect(x: GuidedChrome.addressFieldLeftInset,
                             y: (bounds.height - textHeight) / 2,
                             width: fieldWidth, height: textHeight)
    }

    private var trackingArea: NSTrackingArea?
    private var isHovering = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        updateActiveBorder()
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        updateActiveBorder()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        updateActiveBorder(editing: true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // The notification fires while the field editor still exists, so the
        // end has to be applied explicitly instead of reading currentEditor().
        updateActiveBorder(editing: false)
    }

    private func updateActiveBorder(editing: Bool? = nil) {
        let active = isHovering || (editing ?? (field.currentEditor() != nil))
        layer?.borderWidth = active ? 2 : 0
        layer?.borderColor = active ? LauncherPalette.coral.cgColor : NSColor.clear.cgColor
    }

    /// Test seam: the tracking area normally drives the hover state.
    func debugSetHovering(_ hovering: Bool) {
        isHovering = hovering
        updateActiveBorder()
    }

}

/// The header's sidebar switch: a coral ring marks a visible media panel.
final class GuidedPanelButton: NSButton {
    var panelVisible = false {
        didSet { updateAppearance() }
    }

    init() {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "sidebar.right",
                        accessibilityDescription: "Médias détectés")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(
                pointSize: GuidedChrome.rightIconPointSize,
                weight: GuidedChrome.rightIconWeight))
        toolTip = "Afficher ou masquer les médias détectés"
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        imagePosition = .imageOnly
        wantsLayer = true
        layer?.cornerRadius = 13
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateAppearance() {
        layer?.borderWidth = panelVisible ? 2 : 0
        layer?.borderColor = panelVisible
            ? LauncherPalette.coral.cgColor
            : NSColor.clear.cgColor
        layer?.backgroundColor = panelVisible
            ? LauncherPalette.coral.withAlphaComponent(0.12).cgColor
            : NSColor.clear.cgColor
        contentTintColor = panelVisible ? LauncherPalette.coral : LauncherPalette.ink
    }
}

final class GuidedTopBar: NSView {
    let backButton = ClosureButton(symbol: "chevron.left", tooltip: "Retour") {}
    let forwardButton = ClosureButton(symbol: "chevron.right", tooltip: "Avancer") {}
    let reloadButton = ClosureButton(symbol: "arrow.clockwise", tooltip: "Recharger") {}
    let settingsButton = ClosureButton(symbol: "gearshape", tooltip: "Réglages (⌘,)") {}
    let pageButton = ClosureButton(symbol: "book", tooltip: "Favoris") {}
    let muteButton = ClosureButton(symbol: "speaker.wave.2",
                                   tooltip: "Couper le son de la page") {}
    let panelButton = GuidedPanelButton()
    let imagesButton = ClosureButton(symbol: "photo.on.rectangle",
                                     tooltip: "Images de la page (export)") {}
    let downloadButton = ClosureButton(symbol: "arrow.down.circle",
                                       tooltip: "Téléchargements détectés") {}
    /// The count badges that overlap the picture and download icons.
    let imagesCount = BadgeLabel(labelWithString: "")
    let downloadsCount = BadgeLabel(labelWithString: "")
    private(set) var imageCount = 0
    private(set) var mediaCount = 0
    /// 0 hides the downloads button and shortens the right group; 1 reveals it.
    private(set) var downloadsReveal: CGFloat = 0

    var addressField: NSTextField { addressPill.field }

    private let navGroup = NSView()
    private let reloadIsland = NSView()
    private let rightGroup = NSView()
    private let addressPill = GuidedAddressPill()
    /// Test seam: the header sections, to assert the 16 pt spacing.
    var debugSpacingFrames: (nav: NSRect, pill: NSRect, right: NSRect) {
        (navGroup.frame, addressPill.frame, rightGroup.frame)
    }
    var debugReloadIslandFrame: NSRect { reloadIsland.frame }
    var debugAddressPill: GuidedAddressPill { addressPill }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        styleGlassGroup(navGroup)
        styleGlassGroup(reloadIsland)
        styleGlassGroup(rightGroup)

        for button in [backButton, forwardButton, pageButton] {
            styleGroupedIcon(button, pointSize: GuidedChrome.leftIconPointSize,
                             weight: GuidedChrome.leftIconWeight)
            navGroup.addSubview(button)
        }
        for button in [settingsButton, muteButton, imagesButton, downloadButton, panelButton] {
            styleGroupedIcon(button, pointSize: GuidedChrome.rightIconPointSize,
                             weight: GuidedChrome.rightIconWeight)
            rightGroup.addSubview(button)
        }
        // The reload arrow sits alone after the pill, in its own glass island.
        styleGroupedIcon(reloadButton, pointSize: GuidedChrome.leftIconPointSize,
                         weight: GuidedChrome.leftIconWeight)
        reloadIsland.addSubview(reloadButton)

        addressPill.field.placeholderString = "Colle l'adresse d'une page pour commencer"
        settingsButton.setAccessibilityLabel("Réglages")
        pageButton.setAccessibilityLabel("Favoris")
        muteButton.setAccessibilityLabel("Couper le son de la page")
        panelButton.setAccessibilityLabel("Afficher ou masquer les médias détectés")
        imagesButton.setAccessibilityLabel("Images de la page")
        downloadButton.setAccessibilityLabel("Téléchargements détectés")
        reloadButton.setAccessibilityLabel("Recharger la page")
        backButton.setAccessibilityLabel("Retour")
        downloadButton.alphaValue = 0
        downloadButton.isHidden = true

        imagesCount.font = .monospacedDigitSystemFont(ofSize: 8, weight: .bold)
        imagesCount.alignment = .center
        imagesCount.textColor = .white
        imagesCount.wantsLayer = true
        imagesCount.layer?.cornerRadius = GuidedChrome.badgeSize / 2
        imagesCount.layer?.masksToBounds = true
        imagesCount.layer?.backgroundColor = NSColor.systemRed.cgColor
        imagesCount.isHidden = true
        // The button's accessibility label already announces the count.
        imagesCount.setAccessibilityElement(false)

        downloadsCount.font = .monospacedDigitSystemFont(ofSize: 8, weight: .bold)
        downloadsCount.alignment = .center
        downloadsCount.textColor = .white
        downloadsCount.wantsLayer = true
        downloadsCount.layer?.cornerRadius = GuidedChrome.badgeSize / 2
        downloadsCount.layer?.masksToBounds = true
        downloadsCount.layer?.backgroundColor = NSColor.systemRed.cgColor
        downloadsCount.isHidden = true
        downloadsCount.alphaValue = 0
        downloadsCount.setAccessibilityElement(false)

        for view in [navGroup, addressPill, reloadIsland, rightGroup,
                     imagesCount, downloadsCount] as [NSView] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let controlHeight = GuidedChrome.controlHeight
        // The native lights sit 16.5 pt from the top and left; this 30.5 pt
        // row starts at half that top spacing (8.25) and is centered on them.
        let y = GuidedChrome.topInset
        // 16 pt after the third light ends at 76.5; the rest of the row keeps
        // the same 16 pt spacing between sections and to the right edge.
        let left = GuidedChrome.trafficLightLeftInset
            + GuidedChrome.trafficLightSpacing * 2
            + GuidedChrome.trafficLightHeight
            + GuidedChrome.headerSpacing

        let buttonSize = GuidedChrome.buttonSize
        let buttonSpacing = GuidedChrome.buttonSpacing
        let groupPadding = GuidedChrome.groupPadding
        let buttonY = (controlHeight - buttonSize) / 2
        let navWidth = 3 * buttonSize + 2 * buttonSpacing + 2 * groupPadding
        navGroup.frame = NSRect(x: left, y: y, width: navWidth, height: controlHeight)
        var x = groupPadding
        for button in [backButton, forwardButton, pageButton] {
            button.frame = NSRect(x: x, y: buttonY, width: buttonSize, height: buttonSize)
            x += buttonSize + buttonSpacing
        }

        let rightSpacing = GuidedChrome.rightButtonSpacing
        let reveal = max(0, min(1, downloadsReveal))
        let rightSlots = 4 + reveal
        let rightWidth = rightSlots * buttonSize + max(0, rightSlots - 1) * rightSpacing
            + 2 * groupPadding
        rightGroup.frame = NSRect(x: bounds.width - GuidedChrome.headerSpacing - rightWidth,
                                  y: y, width: rightWidth, height: controlHeight)
        for (index, button) in [settingsButton, muteButton, imagesButton, downloadButton].enumerated() {
            button.frame = NSRect(x: groupPadding + CGFloat(index) * (buttonSize + rightSpacing),
                                  y: buttonY, width: buttonSize, height: buttonSize)
        }
        // The panel switch is always the last icon, at the fixed right edge.
        panelButton.frame = NSRect(x: rightWidth - groupPadding - buttonSize,
                                   y: buttonY, width: buttonSize, height: buttonSize)
        downloadButton.alphaValue = reveal
        downloadButton.isHidden = reveal <= 0.001

        // The reload arrow has its own island after the pill. It uses the same
        // y and height as the pill and the other islands, so the icon centers
        // on the same line: 6 pt from the pill, 16 pt from the right group.
        let reloadWidth = buttonSize + groupPadding * 2
        let reloadX = rightGroup.frame.minX - GuidedChrome.headerSpacing - reloadWidth
        reloadIsland.frame = NSRect(x: reloadX, y: y, width: reloadWidth, height: controlHeight)
        reloadButton.frame = NSRect(x: groupPadding, y: buttonY,
                                    width: buttonSize, height: buttonSize)

        let pillX = navGroup.frame.maxX + GuidedChrome.headerSpacing
        let pillRight = reloadX - GuidedChrome.addressBackGap

        addressPill.frame = NSRect(x: pillX, y: y,
                                   width: max(280, pillRight - pillX),
                                   height: controlHeight)

        updateDownloadsBadge()
        layoutBadge(imagesCount, over: imagesButton, count: imageCount)
        layoutBadge(downloadsCount, over: downloadButton, count: mediaCount)
    }

    /// The count appears only once the column is fully closed, so it never
    /// draws over the sliding panel or the panel icon.
    private func updateDownloadsBadge() {
        let fullyClosed = downloadsReveal >= 0.999
        downloadsCount.isHidden = mediaCount == 0 || !fullyClosed
        downloadsCount.alphaValue = fullyClosed ? 1 : 0
    }

    private func styleGlassGroup(_ group: NSView) {
        group.wantsLayer = true
        group.layer?.cornerRadius = GuidedChrome.controlHeight / 2
        group.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
        group.layer?.borderWidth = 2
        group.layer?.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
    }

    /// Puts a count badge at the top right of its icon. Wider counts (99+)
    /// grow to the right instead of covering the icon.
    private func layoutBadge(_ badge: NSTextField, over button: NSButton, count: Int) {
        guard count > 0, !badge.isHidden, !button.isHidden else {
            badge.frame = .zero
            return
        }
        let size = badgeSize(badge)
        let buttonFrame = button.convert(button.bounds, to: self)
        let overlap = min(size.width, 12)
        badge.frame = NSRect(x: buttonFrame.maxX - overlap + 4,
                             y: max(GuidedChrome.topInset, buttonFrame.minY - 4),
                             width: size.width, height: size.height)
    }

    /// The icon buttons share the glass group's background; the group owns it.
    private func styleGroupedIcon(_ button: NSButton, pointSize: CGFloat, weight: NSFont.Weight) {
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.focusRingType = .none
        button.imagePosition = .imageOnly
        button.contentTintColor = LauncherPalette.ink
        button.image = button.image?.withSymbolConfiguration(
            NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    private func badgeSize(_ badge: NSTextField) -> NSSize {
        let text = badge.stringValue as NSString
        let font = badge.font ?? NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .bold)
        let width = ceil(text.size(withAttributes: [.font: font]).width) + 7
        return NSSize(width: max(GuidedChrome.badgeSize, width), height: GuidedChrome.badgeSize)
    }

    private func popBadge(_ badge: NSTextField) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let layer = badge.layer else { return }
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.65, 1.12, 1.0]
        pop.keyTimes = [0, 0.6, 1]
        pop.duration = 0.28
        pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(pop, forKey: "count-pop")
    }

    /// Shows the detected picture count as a badge over the icon, with a pop
    /// when it grows. Zero hides the badge entirely.
    func setImageCount(_ count: Int) {
        let changed = count != imageCount
        imageCount = count
        imagesCount.stringValue = count > 99 ? "99+" : "\(count)"
        imagesCount.isHidden = count == 0
        imagesCount.layer?.backgroundColor = NSColor.systemRed.cgColor
        imagesCount.textColor = .white
        if changed, count > 0 { popBadge(imagesCount) }
        needsLayout = true
    }

    /// Shows the detected media count over the downloads icon when the media
    /// column is hidden. Zero or a hidden icon hides the badge.
    func setMediaCount(_ count: Int) {
        let changed = count != mediaCount
        mediaCount = count
        downloadsCount.stringValue = count > 99 ? "99+" : "\(count)"
        updateDownloadsBadge()
        downloadsCount.layer?.backgroundColor = NSColor.systemRed.cgColor
        downloadsCount.textColor = .white
        if changed, count > 0, !downloadsCount.isHidden { popBadge(downloadsCount) }
        needsLayout = true
    }

    /// The speaker shows the page's sound state: a slash means muted.
    func setMuted(_ muted: Bool) {
        let symbol = muted ? "speaker.slash" : "speaker.wave.2"
        muteButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(
                pointSize: GuidedChrome.rightIconPointSize,
                weight: GuidedChrome.rightIconWeight))
        muteButton.contentTintColor = muted ? LauncherPalette.coral : LauncherPalette.ink
        muteButton.toolTip = muted ? "Rétablir le son de la page" : "Couper le son de la page"
        muteButton.setAccessibilityLabel(muteButton.toolTip)
    }

    func setPanelVisible(_ visible: Bool) {
        panelButton.panelVisible = visible
    }

    /// Animates the right group from 4 icons to 5 (and back) in sync with the
    /// media column slide.
    func setDownloadsReveal(_ value: CGFloat) {
        downloadsReveal = max(0, min(1, value))
        updateDownloadsBadge()
        needsLayout = true
    }
}

final class GuidedStatusBar: NSView {
    let spinner = NSProgressIndicator()
    let label = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        addSubview(spinner)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        spinner.frame = NSRect(x: 12, y: (bounds.height - 14) / 2, width: 14, height: 14)
        label.frame = NSRect(x: 32, y: (bounds.height - 16) / 2, width: max(0, bounds.width - 42), height: 16)
    }
}

final class GuidedSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let scroll = FitScrollView()
    let countLabel = NSTextField(labelWithString: "0")

    private let titleLabel = NSTextField(labelWithString: "Médias détectés")
    private let hint = NSTextField(wrappingLabelWithString:
        "Connecte-toi, résous le captcha, lance la lecture, puis choisis le média ici.")
    private let sessionButton = ClosureButton(title: "Effacer la session") {}
    private let clearButton = ClosureButton(title: "Vider la liste") {}

    var candidates: [MediaCandidate] = [] {
        didSet { if oldValue != candidates { table.reloadData() } }
    }
    var onDownload: ((MediaCandidate) -> Void)?
    var onCopy: ((MediaCandidate) -> Void)?
    var onClearSession: (() -> Void)?
    var onClearList: (() -> Void)?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        countLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        countLabel.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.maximumNumberOfLines = 4

        sessionButton.controlSize = .small
        sessionButton.font = .systemFont(ofSize: 11)
        sessionButton.toolTip = "Supprime cookies, cache et stockage du navigateur intégré"
        sessionButton.target = self
        sessionButton.action = #selector(clearSession)
        clearButton.controlSize = .small
        clearButton.font = .systemFont(ofSize: 11)
        clearButton.target = self
        clearButton.action = #selector(clearList)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("candidate"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 46
        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.usesAlternatingRowBackgroundColors = false

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        for view in [titleLabel, countLabel, hint, scroll, sessionButton, clearButton] as [NSView] {
            addSubview(view)
        }
    }

    convenience init(title: String, hintText: String) {
        self.init(frame: .zero)
        titleLabel.stringValue = title
        hint.stringValue = hintText
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        titleLabel.frame = NSRect(x: 12, y: 8, width: max(0, width - 80), height: 18)
        countLabel.frame = NSRect(x: width - 56, y: 8, width: 44, height: 18)
        hint.frame = NSRect(x: 12, y: 30, width: max(0, width - 24), height: 56)

        let buttonHeight: CGFloat = 22
        let bottomY = height - 12 - buttonHeight
        sessionButton.frame = NSRect(x: 12, y: bottomY, width: 128, height: buttonHeight)
        clearButton.frame = NSRect(x: 148, y: bottomY, width: 108, height: buttonHeight)

        let listTop: CGFloat = 94
        let listHeight = max(0, bottomY - 8 - listTop)
        scroll.frame = NSRect(x: 12, y: listTop, width: max(0, width - 24), height: listHeight)
        if table.frame.width != scroll.contentSize.width {
            var frame = table.frame
            frame.size.width = scroll.contentSize.width
            table.frame = frame
        }
        table.tableColumns.first?.width = max(120, scroll.contentSize.width)
    }

    @objc private func clearSession() { onClearSession?() }
    @objc private func clearList() { onClearList?() }

    func numberOfRows(in tableView: NSTableView) -> Int {
        candidates.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < candidates.count else { return nil }
        let candidate = candidates[row]
        let view = CandidateRowView()
        view.configure(candidate: candidate) { [weak self] in
            self?.onDownload?(candidate)
        } copy: { [weak self] in
            self?.onCopy?(candidate)
        }
        return view
    }
}

// MARK: - Window content layout

final class GuidedContentView: NSView {
    weak var topBar: NSView?
    weak var statusBar: NSView?
    weak var sidebar: NSView?
    weak var divider: NSView?
    weak var webView: NSView?

    static let topBarHeight = GuidedChrome.topBarHeight
    static let statusBarHeight: CGFloat = 26
    static let sidebarWidth: CGFloat = 340

    /// Target state requested by the panel button. `sidebarProgress` animates
    /// between 1 (fully shown) and 0 (fully hidden).
    var isSidebarVisible = true {
        didSet { needsLayout = true }
    }
    var sidebarProgress: CGFloat = 1 {
        didSet { needsLayout = true }
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let bounds = self.bounds
        let topHeight = Self.topBarHeight
        let statusHeight = Self.statusBarHeight
        let progress = max(0, min(1, sidebarProgress))
        let fullWidth = min(Self.sidebarWidth, max(280, bounds.width * 0.4))
        let sideWidth = fullWidth * progress
        let sidebarShown = progress > 0.001
        let contentHeight = max(0, bounds.height - topHeight - statusHeight)

        topBar?.frame = NSRect(x: 0, y: 0, width: bounds.width, height: topHeight)
        statusBar?.frame = NSRect(x: 0, y: bounds.height - statusHeight,
                                  width: bounds.width, height: statusHeight)
        sidebar?.isHidden = !sidebarShown
        divider?.isHidden = !sidebarShown
        if sidebarShown {
            // Keep the full column width and slide it off the window edge.
            sidebar?.frame = NSRect(x: bounds.width - sideWidth, y: topHeight,
                                    width: fullWidth, height: contentHeight)
            divider?.frame = NSRect(x: bounds.width - sideWidth - 1, y: topHeight,
                                    width: 1, height: contentHeight)
        } else {
            sidebar?.frame = NSRect(x: bounds.width, y: topHeight,
                                    width: fullWidth, height: contentHeight)
            divider?.frame = .zero
        }
        webView?.frame = NSRect(x: 0, y: topHeight,
                                width: max(0, bounds.width - (sidebarShown ? sideWidth + 1 : 0)),
                                height: contentHeight)
    }
}

// MARK: - Candidate row

final class FitScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let table = documentView as? NSTableView else { return }
        var frame = table.frame
        frame.size.width = contentSize.width
        table.frame = frame
        table.tableColumns.first?.width = max(160, contentSize.width)
    }
}

final class CandidateRowView: NSView {
    private let badge = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let originLabel = NSTextField(labelWithString: "")
    private let downloadButton = ClosureButton(symbol: "arrow.down.circle", tooltip: "Télécharger") {}
    private let copyButton = ClosureButton(symbol: "doc.on.doc", tooltip: "Copier le lien") {}

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        badge.font = .systemFont(ofSize: 9, weight: .bold)
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 4
        badge.layer?.masksToBounds = true

        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        originLabel.font = .systemFont(ofSize: 10)
        originLabel.textColor = .tertiaryLabelColor
        originLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        downloadButton.controlSize = .small
        downloadButton.font = .systemFont(ofSize: 11, weight: .semibold)
        copyButton.controlSize = .small
        copyButton.font = .systemFont(ofSize: 11)
        downloadButton.setContentHuggingPriority(.required, for: .horizontal)
        copyButton.setContentHuggingPriority(.required, for: .horizontal)

        let text = NSStackView(views: [nameLabel, originLabel])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1

        let actions = NSStackView(views: [copyButton, downloadButton])
        actions.orientation = .horizontal
        actions.spacing = 6

        let row = NSStackView(views: [badge, text, NSView(), actions])
        row.orientation = .horizontal
        row.spacing = 6
        row.alignment = .centerY

        addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            // Keep the actions clear of the sidebar's overlay scroller.
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            badge.widthAnchor.constraint(equalToConstant: 40),
            badge.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Smoke tests must click the control the user actually sees.
    func debugClickDownload() { downloadButton.performClick(nil) }

    var debugDownloadFrame: NSRect { downloadButton.convert(downloadButton.bounds, to: self) }

    func debugDownloadHitTestable(in window: NSWindow) -> Bool {
        let point = downloadButton.convert(NSPoint(x: downloadButton.bounds.midX,
                                                   y: downloadButton.bounds.midY), to: nil)
        guard let hit = window.contentView?.hitTest(point) else { return false }
        return hit === downloadButton || hit.isDescendant(of: downloadButton)
    }

    func configure(candidate: MediaCandidate, download: @escaping () -> Void, copy: @escaping () -> Void) {
        badge.stringValue = candidate.typeLabel
        nameLabel.stringValue = candidate.fileName
        originLabel.stringValue = candidate.originLabel + (candidate.note.map { " · \($0)" } ?? "")
        badge.textColor = badgeColor(candidate.typeLabel)
        badge.layer?.backgroundColor = badgeColor(candidate.typeLabel).withAlphaComponent(0.14).cgColor
        downloadButton.onClick = download
        copyButton.onClick = copy
    }

    private func badgeColor(_ label: String) -> NSColor {
        switch label {
        case "HLS", "DASH": return .systemOrange
        case "MP3", "M4A", "AAC", "OGG", "WAV", "FLAC": return .systemPurple
        default: return .systemBlue
        }
    }
}
