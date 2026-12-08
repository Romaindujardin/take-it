import AppKit
import Foundation

enum SelfTest {
    private static var failures = 0

    static func run(arguments: [String]) -> Never {
        print("Take It — vérification interne")
        let settings = AppSettings.load()

        let ytdlp = ToolLocator.find("yt-dlp", override: settings.ytdlpPath)
        check("yt-dlp présent", ytdlp != nil, ytdlp ?? "introuvable")
        if let ytdlp {
            let version = ToolLocator.capture(ytdlp, ["--version"])
            check("yt-dlp --version", version.status == 0,
                  version.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        let ffmpeg = ToolLocator.find("ffmpeg", override: settings.ffmpegPath)
        check("ffmpeg présent", ffmpeg != nil, ffmpeg ?? "introuvable")

        let jsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("takeit-sniffer.js")
        do {
            try MediaSniffer.script.write(to: jsURL, atomically: true, encoding: .utf8)
            check("script du sniffeur écrit", true, jsURL.path)
        } catch {
            check("script du sniffeur écrit", false, error.localizedDescription)
        }
        if let node = ToolLocator.find("node", override: "") {
            let syntax = ToolLocator.capture(node, ["--check", jsURL.path])
            check("syntaxe JS du sniffeur", syntax.status == 0,
                  syntax.output.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            print("SKIP  node absent : syntaxe JS non vérifiée")
        }

        let selector1080 = Engine.formatSelector(maxHeight: 1080, audioOnly: false)
        check("sélecteur 1080p", selector1080.contains("height<=1080"), selector1080)
        check("sélecteur audio", Engine.formatSelector(maxHeight: 0, audioOnly: true) == "bestaudio/best")
        check("en-tête nettoyé", Engine.cleanHeader(" https://x.test/a\r\nInjected: 1 ") == "https://x.test/aInjected: 1")
        check("hauteurs aberrantes filtrées",
              Engine.parseProbe(Data("""
              {"title":"t","formats":[{"height":27,"vcodec":"h264"},{"height":720,"vcodec":"h264"}]}
              """.utf8))?.heights == [720])
        check("proxy HTTP", Engine.proxyDictionary(from: "http://127.0.0.1:8888") != nil)
        check("proxy SOCKS", Engine.proxyDictionary(from: "socks5://127.0.0.1:1080") != nil)
        check("identifiants proxy",
              Engine.proxyAuthorization(from: "http://user:p%40ss@127.0.0.1:8080")
                == "Basic " + Data("user:p@ss".utf8).base64EncodedString())

        let cookieDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("takeit-cookies-\(UUID().uuidString)", isDirectory: true)
        let cookieFile = Engine.cookieFile(for: "https://cdn.example.com/watch/video",
                                           header: "sid=abc; theme=dark",
                                           directory: cookieDirectory)
        let cookieText = cookieFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let cookieMode = (try? FileManager.default.attributesOfItem(atPath: cookieFile?.path ?? "")[.posixPermissions] as? NSNumber)?.intValue
        check("fichier de cookies Netscape",
              cookieFile != nil && cookieText.contains("cdn.example.com\tFALSE") && cookieText.contains("\tsid\tabc"),
              cookieFile?.lastPathComponent ?? "nil")
        check("cookies lisibles par le propriétaire uniquement", cookieMode == 0o600,
              cookieMode.map { String($0, radix: 8) } ?? "nil")
        try? FileManager.default.removeItem(at: cookieDirectory)

        let sessionCookies: [HTTPCookie] = [
            ["name": "sid", "value": "1", "domain": ".example.com", "path": "/"],
            ["name": "sec", "value": "2", "domain": "example.com", "path": "/", "secure": true],
            ["name": "admin", "value": "3", "domain": "example.com", "path": "/admin"]
        ].compactMap { params in
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: params["name"]!, .value: params["value"]!,
                .domain: params["domain"]!, .path: params["path"]!
            ]
            if params["secure"] as? Bool == true { properties[.secure] = "TRUE" }
            return HTTPCookie(properties: properties)
        }
        check("cookie du bon domaine",
              CookieJar.header(for: "https://www.example.com/video.mp4", cookies: sessionCookies).contains("sid=1"))
        check("cookie sécurisé ignoré en HTTP",
              !CookieJar.header(for: "http://www.example.com/video.mp4", cookies: sessionCookies).contains("sec=2"))
        check("cookie hors domaine ignoré",
              !CookieJar.header(for: "https://evil.test/video.mp4", cookies: sessionCookies).contains("sid=1"))
        check("cookie limité à son chemin",
              !CookieJar.header(for: "https://example.com/video.mp4", cookies: sessionCookies).contains("admin=3") &&
              CookieJar.header(for: "https://example.com/admin/file", cookies: sessionCookies).contains("admin=3"))
        check("média sans extension (mime)",
              Engine.preferredExtension(for: "https://x.test/videoplayback?mime=video%2Fmp4") == "mp4")

        let ffmpegArguments = Engine.ffmpegArguments(url: "https://x.test/live.m3u8", headers: [:],
                                                     proxy: "", insecureTLS: false,
                                                     audioOnly: false, audioFormat: "mp3",
                                                     destination: "/tmp/takeit-test.mp4")
        check("ffmpeg compatible audio non-AAC", !ffmpegArguments.contains("aac_adtstoasc"))
        let audioArguments = Engine.ffmpegArguments(url: "https://x.test/live.m3u8", headers: [:],
                                                    proxy: "", insecureTLS: false,
                                                    audioOnly: true, audioFormat: "mp3",
                                                    destination: "/tmp/takeit-test.mp3")
        check("ffmpeg extrait l'audio en MP3",
              audioArguments.contains("-vn") && audioArguments.contains("libmp3lame"))

        let crossHeaders = DirectDownload.redirectedHeaders(
            from: ["Cookie": "sid=1", "Authorization": "Bearer x", "User-Agent": "UA"],
            originalHost: "media.example.com", newHost: "cdn.other.com",
            proxyAuthorization: "Basic abc")
        check("redirection sans fuite de cookie",
              crossHeaders["Cookie"] == nil && crossHeaders["Authorization"] == nil
                && crossHeaders["User-Agent"] == "UA"
                && crossHeaders["Proxy-Authorization"] == "Basic abc")
        let sameHostHeaders = DirectDownload.redirectedHeaders(
            from: ["Cookie": "sid=1", "Authorization": "Bearer x"],
            originalHost: "media.example.com", newHost: "media.example.com",
            proxyAuthorization: nil)
        check("redirection même hôte conserve les cookies",
              sameHostHeaders["Cookie"] == "sid=1" && sameHostHeaders["Authorization"] == "Bearer x")
        check("redirection vers un sous-domaine conserve les cookies",
              DirectDownload.redirectedHeaders(from: ["Cookie": "sid=1"],
                                               originalHost: "example.com", newHost: "www.example.com",
                                               proxyAuthorization: nil)["Cookie"] == "sid=1")
        check("redirection entre domaines frères sans cookies",
              DirectDownload.redirectedHeaders(from: ["Cookie": "sid=1"],
                                               originalHost: "www.example.com", newHost: "api.example.com",
                                               proxyAuthorization: nil)["Cookie"] == nil)

        let cookieArgs = Engine.downloadArguments(url: "https://x.test/a.mp4", selector: "best",
                                                   settings: AppSettings(), referer: nil,
                                                   cookie: "sid=secret", userAgent: nil,
                                                   audioOnly: false, audioFormat: "mp3",
                                                   forceMP4: true, outputTemplate: "/tmp/x.%(ext)s")
        check("cookie jamais passé en argv",
              !cookieArgs.contains(where: { $0.contains("Cookie:") || $0.contains("sid=secret") }))
        // A piped stdout hides yt-dlp's progress unless --progress is explicit:
        // without it the download ran while the UI stayed at 0 %.
        check("progression forcée pour yt-dlp",
              cookieArgs.contains("--progress") && cookieArgs.contains("--newline"))
        check("proxy SOCKS détecté",
              Engine.isSOCKSProxy("socks5://127.0.0.1:1080") && !Engine.isSOCKSProxy("http://127.0.0.1:8080"))

        let legacySettings = Data(#"{"downloadDirectory":"/tmp/takeit","maxHeight":720}"#.utf8)
        let decodedSettings = try? JSONDecoder().decode(AppSettings.self, from: legacySettings)
        check("réglages tolérants aux champs manquants",
              decodedSettings?.downloadDirectory == "/tmp/takeit" && decodedSettings?.maxHeight == 720
                && decodedSettings?.maxConcurrent == 2 && decodedSettings?.blockPopups == false,
              decodedSettings.map { "\($0.maxConcurrent) simultané(s)" } ?? "décodage impossible")
        check("pop-ups autorisés par défaut", AppSettings().blockPopups == false)
        var popupSettings = AppSettings()
        popupSettings.blockPopups = true
        let savedPopupSettings = try? JSONEncoder().encode(popupSettings)
        let reloadedPopupSettings = savedPopupSettings.flatMap {
            try? JSONDecoder().decode(AppSettings.self, from: $0)
        }
        check("réglage pop-up persistant", reloadedPopupSettings?.blockPopups == true)

        let legacyJob = Data(#"{"url":"https://x.test/a.mp4"}"#.utf8)
        let decodedJob = try? JSONDecoder().decode(MediaJob.self, from: legacyJob)
        check("file tolérante aux champs manquants",
              decodedJob?.url == "https://x.test/a.mp4" && decodedJob?.status == .queued)

        let model = BrowserModel()
        model.addCandidate(url: "blob:https://example.com/9d1e", kind: "pick", page: nil, note: nil)
        model.addCandidate(url: "https://example.com/media/a.mp4", kind: "pick", page: nil, note: nil)
        check("candidat blob refusé",
              model.candidates.count == 1 && model.candidates.first?.url == "https://example.com/media/a.mp4")

        let progress = Engine.parseProgress("TAKEITPROG| 42.0%| 1.2MiB/s|00:03|100|200")
        check("parsing progression", progress != nil && abs((progress?.percent ?? 0) - 0.42) < 0.0001,
              progress.map { "\($0.percent)" } ?? "nil")
        // HLS fragment estimates come as floats: the total must still be shown.
        check("progression avec total décimal",
              Engine.parseProgress("TAKEITPROG|  7.4%|  14.55MiB/s|02:04|150170816|2036780734.419753")?.total == 2_036_780_734,
              Engine.parseProgress("TAKEITPROG|  7.4%|  14.55MiB/s|02:04|150170816|2036780734.419753").map { "\($0.total)" } ?? "nil")
        check("parsing fichier final",
              Engine.parseFileLine("TAKEITFILE|/tmp/a.mp4") == "/tmp/a.mp4")

        check("détection HLS", EngineHint.kind(of: "https://x.test/live/index.m3u8?token=1") == .manifest)
        check("détection MP4", EngineHint.kind(of: "https://x.test/a/b.mp4") == .mediaFile)
        check("URL inconnue", EngineHint.kind(of: "https://x.test/watch?v=1") == .unknown)
        check("nettoyage de nom", Engine.sanitizedFileName("a/b:c", fallback: "x") == "a-b-c")

        let encodedImage = PageImage(url: "https://cdn.test/a/photo%20fin.jpg?x=1")
        check("nom d'image depuis l'URL", encodedImage.suggestedFileName == "photo fin.jpg",
              encodedImage.suggestedFileName)
        check("extension d'image déduite du type MIME",
              ImageFormats.fileName(for: PageImage(url: "https://cdn.test/image"), mime: "image/png") == "image.png")
        check("extension d'image corrigée",
              ImageFormats.fileName(for: PageImage(url: "https://cdn.test/image.php"), mime: "image/jpeg") == "image.jpg")
        check("page web refusée comme image",
              ImageFormats.isWebPage("text/html") && ImageFormats.isWebPage("application/json")
                && !ImageFormats.isWebPage("image/png"))

        var crossHost = URLRequest(url: URL(string: "https://evil.test/pic.jpg")!)
        crossHost.setValue("sid=secret", forHTTPHeaderField: "Cookie")
        crossHost.setValue("Bearer x", forHTTPHeaderField: "Authorization")
        crossHost.setValue("https://page.test/", forHTTPHeaderField: "Referer")
        let cleanedRedirect = RedirectPolicy.clean(crossHost, originalHost: "cdn.example.com")
        check("redirection d'image sans fuite de cookie",
              cleanedRedirect.value(forHTTPHeaderField: "Cookie") == nil
                && cleanedRedirect.value(forHTTPHeaderField: "Authorization") == nil
                && cleanedRedirect.value(forHTTPHeaderField: "Referer") == "https://page.test/")
        var sameHost = URLRequest(url: URL(string: "https://cdn.example.com/other.jpg")!)
        sameHost.setValue("sid=1", forHTTPHeaderField: "Cookie")
        check("redirection d'image même hôte conserve les cookies",
              RedirectPolicy.clean(sameHost, originalHost: "cdn.example.com")
                .value(forHTTPHeaderField: "Cookie") == "sid=1")

        check("titre opaque reconnu",
              Engine.isOpaqueTitle("uniIl5zb0ow0so1zj7fmK5i65tNYncOSA6A")
                && !Engine.isOpaqueTitle("L'Amour ouf (2024)")
                && !Engine.isOpaqueTitle("sample-5s"))
        let pageTitled = MediaJob(url: "https://x.test/a.m3u8",
                                  pageTitle: "L'Amour ouf (2024)",
                                  title: "uniIl5zb0ow0so1zj7fmK5i65tNYncOSA6A")
        check("titre de page préféré au hash", pageTitled.displayTitle == "L'Amour ouf (2024)",
              pageTitled.displayTitle)
        check("titre de page principal préféré à celui du cadre",
              BrowserModel.preferredPageTitle(main: "Lodibo - L'Amour ouf (2024)",
                                              frame: "Sharecloudy - Swift. Streamlined. Safe.")
                == "Lodibo - L'Amour ouf (2024)")
        check("titre du cadre utilisé sans titre principal",
              BrowserModel.preferredPageTitle(main: "  ", frame: "Sharecloudy") == "Sharecloudy")
        check("nom de fichier depuis le titre de page",
              Engine.outputTemplate(directory: URL(fileURLWithPath: "/tmp"),
                                    templateName: "%(title).150B [%(id)s].%(ext)s",
                                    literalTitle: "L'Amour ouf (2024)")
                == "/tmp/L'Amour ouf (2024) [%(id)s].%(ext)s")
        check("modèle de nom inchangé sans titre de page",
              Engine.outputTemplate(directory: URL(fileURLWithPath: "/tmp"),
                                    templateName: "%(title)s.%(ext)s",
                                    literalTitle: nil)
                == "/tmp/%(title)s.%(ext)s")

        var historyCalendar = Calendar(identifier: .gregorian)
        historyCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let historyNow = Date(timeIntervalSince1970: 1_700_000_000)
        check("historique : coupure à 30 jours",
              HistoryPolicy.cutoff(for: 30, now: historyNow, calendar: historyCalendar)
                == historyCalendar.date(byAdding: .day, value: -30, to: historyNow))
        check("historique : conservation indéfinie",
              HistoryPolicy.cutoff(for: 0, now: historyNow, calendar: historyCalendar) == nil)
        check("historique : libellés",
              HistoryPolicy.label(for: 1) == "1 jour"
                && HistoryPolicy.label(for: 5) == "5 jours"
                && HistoryPolicy.label(for: 0) == "Indéfiniment")
        check("historique : options de conservation",
              HistoryPolicy.options == [1, 5, 15, 30, 0])

        let badgeBar = GuidedTopBar(frame: NSRect(x: 0, y: 0, width: 1180,
                                                  height: GuidedChrome.topBarHeight))
        badgeBar.setImageCount(0)
        badgeBar.layout()
        check("badge d'images masqué à zéro", badgeBar.imagesCount.isHidden)
        badgeBar.setImageCount(12)
        badgeBar.layout()
        let badgeFrame = badgeBar.imagesCount.frame
        check("badge d'images visible dans la barre",
              !badgeBar.imagesCount.isHidden
                && badgeFrame.minX >= 0 && badgeFrame.maxX <= badgeBar.bounds.maxX
                && badgeFrame.minY >= 0 && badgeFrame.maxY <= badgeBar.bounds.maxY)
        let imagesFrame = badgeBar.imagesButton.convert(badgeBar.imagesButton.bounds, to: badgeBar)
        check("badge d'images chevauche le bouton",
              badgeFrame.intersects(imagesFrame))
        check("badge d'images transparent aux clics",
              badgeBar.imagesCount.hitTest(NSPoint(x: 2, y: 2)) == nil)
        badgeBar.setImageCount(120)
        badgeBar.layout()
        check("badge d'images plafonné à 99+",
              badgeBar.imagesCount.stringValue == "99+"
                && badgeBar.imagesCount.frame.width > 30
                && abs(badgeBar.imagesCount.frame.height - GuidedChrome.badgeSize) < 0.5)

        let rowCenter = GuidedChrome.topInset + GuidedChrome.controlHeight / 2
        let lightTop = GuidedChrome.trafficLightTitlebarHeight
            - (GuidedChrome.trafficLightNativeTop - GuidedChrome.trafficLightShift
               + GuidedChrome.trafficLightHeight)
        let lightCenter = lightTop + GuidedChrome.trafficLightHeight / 2
        check("rangée guidée centrée sur les feux", abs(rowCenter - lightCenter) < 0.01)

        let guided = GuidedBrowserController.shared
        // Screenshot helper: load a demo page into the real guided window when
        // asked, so README captures can show the current header with content.
        if let demo = ProcessInfo.processInfo.environment["TAKEIT_SCREENSHOT_DEMO"],
           !demo.isEmpty {
            guided.show(initialURL: demo)
            // Off-screen windows do not paint their WKWebView; bring the real
            // window onto the screen for the README capture.
            if let window = guided.windowForTesting {
                window.setFrameOrigin(NSPoint(x: 120, y: 80))
                window.orderFrontRegardless()
            }
        } else {
            guided.show()
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
        if let window = guided.windowForTesting {
            let expectedY = GuidedChrome.trafficLightNativeTop - GuidedChrome.trafficLightShift
            let lightTypes: [(String, NSWindow.ButtonType, CGFloat)] = [
                ("fermer", .closeButton, 0),
                ("réduire", .miniaturizeButton, GuidedChrome.trafficLightSpacing),
                ("zoom", .zoomButton, GuidedChrome.trafficLightSpacing * 2)
            ]
            for (name, type, nativeOffset) in lightTypes {
                guard let button = window.standardWindowButton(type) else {
                    check("feu guidé \(name) présent", false)
                    continue
                }
                let expectedX = GuidedChrome.trafficLightLeftInset + nativeOffset
                check("feu guidé \(name) à 16,5 pt du haut et de la gauche",
                      abs(button.frame.origin.y - expectedY) < 0.5
                        && abs(button.frame.origin.x - expectedX) < 0.5)
            }
            if let content = window.contentView as? GuidedContentView,
               let topBar = content.topBar,
               let web = content.webView,
               let side = content.sidebar {
                check("barre guidée à \(String(format: "%.2f", GuidedChrome.topBarHeight).replacingOccurrences(of: ".", with: ",")) pt",
                  abs(topBar.frame.height - GuidedChrome.topBarHeight) < 0.5)
                check("contenu sous la barre guidée",
                      abs(web.frame.minY - GuidedChrome.topBarHeight) < 0.5
                        && abs(side.frame.minY - GuidedChrome.topBarHeight) < 0.5)
                if let guidedBar = topBar as? GuidedTopBar {
                    let spacing = guidedBar.debugSpacingFrames
                    let lightRight = GuidedChrome.trafficLightLeftInset
                        + GuidedChrome.trafficLightSpacing * 2
                        + GuidedChrome.trafficLightHeight
                    check("espacement du header à \(Int(GuidedChrome.headerSpacing)) pt",
                          abs(spacing.nav.minX - lightRight - GuidedChrome.headerSpacing) < 0.5
                            && abs(spacing.pill.minX - spacing.nav.maxX - GuidedChrome.headerSpacing) < 0.5
                            && abs(spacing.right.minX - spacing.pill.maxX - GuidedChrome.headerSpacing) < 0.5
                            && abs(guidedBar.bounds.width - spacing.right.maxX - GuidedChrome.headerSpacing) < 0.5
                            && abs(GuidedChrome.topInset - lightTop / 2) < 0.01
                            && abs(GuidedChrome.bottomInset - GuidedChrome.headerSpacing) < 0.5)
                    check("rangée guidée à 8,25 pt et 30,5 pt",
                          abs(spacing.nav.minY - GuidedChrome.topInset) < 0.5
                            && abs(spacing.nav.height - GuidedChrome.controlHeight) < 0.5
                            && abs(spacing.pill.minY - GuidedChrome.topInset) < 0.5
                            && abs(spacing.pill.height - GuidedChrome.controlHeight) < 0.5
                            && abs(spacing.right.minY - GuidedChrome.topInset) < 0.5
                            && abs(spacing.right.height - GuidedChrome.controlHeight) < 0.5)
                    let buttons = [guidedBar.backButton, guidedBar.forwardButton,
                                   guidedBar.reloadButton, guidedBar.openButton,
                                   guidedBar.pageButton, guidedBar.pickButton,
                                   guidedBar.imagesButton]
                    check("éléments du header réduits",
                          buttons.allSatisfy { abs($0.frame.width - GuidedChrome.buttonSize) < 0.5
                                                && abs($0.frame.height - GuidedChrome.buttonSize) < 0.5 })
                    check("icônes de gauche à \(Int(GuidedChrome.leftIconPointSize)) pt",
                          abs(GuidedChrome.leftIconPointSize - GuidedChrome.buttonSize / 2) < 0.01)
                    check("icônes de droite à \(String(format: "%.2f", GuidedChrome.rightIconPointSize).replacingOccurrences(of: ".", with: ",")) pt",
                          abs(GuidedChrome.rightIconPointSize - GuidedChrome.buttonSize * 2 / 3) < 0.01)
                    let rightButtons = [guidedBar.openButton, guidedBar.pageButton,
                                        guidedBar.pickButton, guidedBar.imagesButton]
                    let rightSteps = zip(rightButtons, rightButtons.dropFirst()).map { pair in
                        pair.1.frame.minX - pair.0.frame.maxX
                    }
                    check("espacement des icônes de droite à \(Int(GuidedChrome.rightButtonSpacing)) pt",
                          rightSteps.allSatisfy { abs($0 - GuidedChrome.rightButtonSpacing) < 0.5 })
                    let pill = guidedBar.debugAddressPill
                    check("texte de recherche aligné à gauche",
                          guidedBar.addressField.alignment == .left)
                    check("champ de recherche à gauche comme initialement",
                          abs(pill.field.frame.minX - GuidedChrome.addressFieldLeftInset) < 0.5
                            && abs(pill.field.frame.maxX
                                   - (pill.bounds.maxX - GuidedChrome.addressFieldRightInset)) < 0.5)
                    check("champ de recherche centré verticalement",
                          abs(pill.field.frame.midY - pill.bounds.midY) < 0.5)
                    check("texte de recherche réduit d'1/3",
                          abs((pill.field.font?.pointSize ?? 0) - GuidedChrome.searchTextSize) < 0.01)
                    check("pastille suivie au survol", !pill.trackingAreas.isEmpty)
                    check("champ compris dans la pastille", pill.bounds.contains(pill.field.frame))
                    check("barre de recherche inactive sans survol", pill.layer?.borderWidth == 0)
                    pill.debugSetHovering(true)
                    let pillColor = pill.layer?.borderColor.flatMap { NSColor(cgColor: $0) }
                    check("barre de recherche active au survol",
                          pill.layer?.borderWidth == 2
                            && pillColor?.isEqual(LauncherPalette.coral) == true)
                    pill.debugSetHovering(false)
                    check("barre de recherche inactive après survol", pill.layer?.borderWidth == 0)
                    // Real sequence: hover, click into the field, move the mouse
                    // away while the caret keeps blinking.
                    pill.debugSetHovering(true)
                    window.makeFirstResponder(guidedBar.addressField)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                    pill.debugSetHovering(false)
                    let editingColor = pill.layer?.borderColor.flatMap { NSColor(cgColor: $0) }
                    check("barre de recherche active pendant l'édition",
                          pill.layer?.borderWidth == 2
                            && editingColor?.isEqual(LauncherPalette.coral) == true)
                    window.makeFirstResponder(nil)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                    check("barre de recherche inactive après édition",
                          pill.layer?.borderWidth == 0)
                } else {
                    check("barre guidée typée", false)
                }
            } else {
                check("contenu guidé lisible", false)
            }
            window.setContentSize(NSSize(width: 980, height: 620))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
            for (name, type, nativeOffset) in lightTypes {
                guard let button = window.standardWindowButton(type) else { continue }
                let expectedX = GuidedChrome.trafficLightLeftInset + nativeOffset
                check("feu guidé \(name) après resize",
                      abs(button.frame.origin.y - expectedY) < 0.5
                        && abs(button.frame.origin.x - expectedX) < 0.5)
            }
            window.setContentSize(NSSize(width: 900, height: 560))
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))
            if let content = window.contentView as? GuidedContentView,
               let topBar = content.topBar as? GuidedTopBar {
                check("barre guidée à \(String(format: "%.2f", GuidedChrome.topBarHeight).replacingOccurrences(of: ".", with: ",")) pt sur 900 de large",
                      abs(topBar.frame.height - GuidedChrome.topBarHeight) < 0.5)
                let spacing = topBar.debugSpacingFrames
                let left = GuidedChrome.trafficLightLeftInset
                    + GuidedChrome.trafficLightSpacing * 2
                    + GuidedChrome.trafficLightHeight
                    + GuidedChrome.headerSpacing
                check("espacement 16 à 900 de large",
                      abs(spacing.nav.minX - left) < 0.5
                        && abs(spacing.pill.minX - spacing.nav.maxX - GuidedChrome.headerSpacing) < 0.5
                        && abs(spacing.right.minX - spacing.pill.maxX - GuidedChrome.headerSpacing) < 0.5
                        && abs(topBar.bounds.width - spacing.right.maxX - GuidedChrome.headerSpacing) < 0.5)
            } else {
                check("contenu guidé à 900 de large", false)
            }
            window.close()
        } else {
            check("fenêtre guidée avec feux natifs", false)
        }

        if arguments.contains("--network") {
            networkChecks(settings: settings, ytdlp: ytdlp)
        }

        print(failures == 0 ? "RÉSULTAT : OK" : "RÉSULTAT : \(failures) échec(s)")
        // Screenshot helper: keep the real windows on screen long enough to
        // capture them; the normal self-test exits immediately.
        if let hold = ProcessInfo.processInfo.environment["TAKEIT_SCREENSHOT_HOLD"],
           let seconds = Double(hold), seconds > 0 {
            RunLoop.current.run(until: Date().addingTimeInterval(seconds))
        }
        exit(failures == 0 ? 0 : 1)
    }

    private static func networkChecks(settings: AppSettings, ytdlp: String?) {
        let testURL = "https://download.samplelib.com/mp4/sample-5s.mp4"
        guard let url = URL(string: testURL) else { return }

        // Direct HTTP engine
        let destination = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("takeit-selftest-\(UUID().uuidString).mp4")
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<URL, Error>?

        let download = DirectDownload(url: url,
                                      headers: ["User-Agent": AppSettings.defaultUA],
                                      proxy: "",
                                      insecureTLS: settings.insecureTLS,
                                      destination: destination,
                                      onProgress: { _, _, _, _ in },
                                      onFinish: { outcome in
            result = outcome
            semaphore.signal()
        })
        download.start()
        let deadline = Date().addingTimeInterval(90)
        while semaphore.wait(timeout: .now()) == .timedOut, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }

        switch result {
        case .success(let file):
            let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
            check("téléchargement direct réseau", size > 1000, "\(size) octets")
            try? FileManager.default.removeItem(at: file)
        case .failure(let error):
            check("téléchargement direct réseau", false, error.localizedDescription)
        case .none:
            check("téléchargement direct réseau", false, "délai dépassé")
        }

        // A web page must never be saved as if it were the media.
        let pageDestination = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("takeit-page-\(UUID().uuidString).html")
        let pageSemaphore = DispatchSemaphore(value: 0)
        var pageRejected = false
        if let pageURL = URL(string: "https://example.com") {
            let pageDownload = DirectDownload(url: pageURL,
                                              headers: [:],
                                              proxy: "",
                                              insecureTLS: settings.insecureTLS,
                                              destination: pageDestination,
                                              onProgress: { _, _, _, _ in },
                                              onFinish: { result in
                if case .failure = result { pageRejected = true }
                pageSemaphore.signal()
            })
            pageDownload.start()
            let pageDeadline = Date().addingTimeInterval(45)
            while pageSemaphore.wait(timeout: .now()) == .timedOut, Date() < pageDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
        }
        check("page HTML refusée", pageRejected)
        try? FileManager.default.removeItem(at: pageDestination)

        // yt-dlp probe engine
        guard let ytdlp else { return }
        let probeSemaphore = DispatchSemaphore(value: 0)
        var stdout = ""
        var probeStatus: Int32 = -1
        let process = LineProcess()
        process.launch(executable: ytdlp,
                       arguments: Engine.probeArguments(url: testURL, settings: settings),
                       onLine: { line, isError in
            if !isError { stdout += line + "\n" }
        },
                       onExit: { status in
            probeStatus = status
            probeSemaphore.signal()
        })
        let probeDeadline = Date().addingTimeInterval(120)
        while probeSemaphore.wait(timeout: .now()) == .timedOut, Date() < probeDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let info = Engine.parseProbe(Data(stdout.utf8))
        check("sonde yt-dlp réseau", probeStatus == 0 && info != nil,
              "code \(probeStatus), titre « \(info?.title ?? "nil") »")

        // Full yt-dlp download through the same argument builder the app uses.
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("takeit-dl-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let template = tempDir.appendingPathComponent("selftest.%(ext)s").path
        let downloadArgs = Engine.downloadArguments(url: testURL,
                                                    selector: "best",
                                                    settings: settings,
                                                    referer: nil,
                                                    cookie: nil,
                                                    userAgent: nil,
                                                    audioOnly: false,
                                                    audioFormat: "mp3",
                                                    forceMP4: true,
                                                    outputTemplate: template)
        var runOutput = ""
        var progressLines = 0
        var lastPercent = 0.0
        var runStatus: Int32 = -1
        let runSemaphore = DispatchSemaphore(value: 0)
        let run = LineProcess()
        run.launch(executable: ytdlp,
                   arguments: downloadArgs,
                   onLine: { line, isError in
            if !isError, !line.hasPrefix("TAKEITPROG|") { runOutput += line + "\n" }
            if let progress = Engine.parseProgress(line) {
                progressLines += 1
                lastPercent = max(lastPercent, progress.percent)
            }
        },
                   onExit: { status in
            runStatus = status
            runSemaphore.signal()
        })
        let runDeadline = Date().addingTimeInterval(180)
        while runSemaphore.wait(timeout: .now()) == .timedOut, Date() < runDeadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: tempDir.path)) ?? []
        var maxSize = 0
        for file in files {
            let path = tempDir.appendingPathComponent(file).path
            if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
               let number = attributes[.size] as? NSNumber {
                maxSize = max(maxSize, number.intValue)
            }
        }
        check("téléchargement complet via yt-dlp", runStatus == 0 && maxSize > 1000,
              "code \(runStatus), \(files.count) fichier(s), \(maxSize) octets")
        check("progression reçue de yt-dlp", progressLines > 0,
              "\(progressLines) ligne(s), max \(Int(lastPercent * 100)) %")
        if runStatus != 0 {
            print(runOutput.suffix(800))
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    private static func check(_ name: String, _ passed: Bool, _ detail: String = "") {
        if !passed { failures += 1 }
        let suffix = detail.isEmpty ? "" : " — \(detail)"
        print("\(passed ? "PASS" : "FAIL")  \(name)\(suffix)")
    }
}
