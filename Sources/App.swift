import AppKit

private final class PopupSmokeState {
    var blocked = false
    var userLink = false
    var allowed = false
    var visible = false
    var background = false
    var loaded = false
    var sniffer = false
    var message = false
    var direct = false
    var directBlocked = false
    var closed = false
    var mainClosed = false
    var reopened = false
    var reopenedPopup = false
    var closedAgain = false
    var limit = false
    var directLimit = false
}

enum TakeItApplication {
    private static var delegate: AppDelegate?

    static func run() -> Never {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        Self.delegate = delegate
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        if CommandLine.arguments.contains("--smoke"),
           !CommandLine.arguments.contains("--smoke-guided"),
           !CommandLine.arguments.contains("--smoke-pick"),
           !CommandLine.arguments.contains("--smoke-blob"),
           !CommandLine.arguments.contains("--smoke-images"),
           !CommandLine.arguments.contains("--smoke-popup"),
           !CommandLine.arguments.contains("--smoke-history"),
           !CommandLine.arguments.contains("--smoke-history-live"),
           !CommandLine.arguments.contains("--smoke-launch") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                NSApp.terminate(nil)
            }
        }
        app.run()
        exit(0)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private var settingsController: SettingsWindowController?


    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        let arguments = CommandLine.arguments
        let captureIndex = arguments.firstIndex(of: "--capture-bar")
        let capturePath = captureIndex.flatMap { index in
            index + 1 < arguments.count ? arguments[index + 1] : nil
        }
        let addCaptureIndex = arguments.firstIndex(of: "--capture-add")
        let addCapturePath = addCaptureIndex.flatMap { index in
            index + 1 < arguments.count ? arguments[index + 1] : nil
        }
        let capture = capturePath != nil || addCapturePath != nil
        let smoke = arguments.contains {
            $0.hasPrefix("--smoke") || $0 == "--selftest"
        } || capture
        if smoke {
            // Isolate settings, queue and session cookies from the real app.
            AppSettings.supportOverride = FileManager.default.temporaryDirectory
                .appendingPathComponent("TakeItSmoke-\(ProcessInfo.processInfo.processIdentifier)",
                                        isDirectory: true)
        }
        let liveHistory = arguments.contains("--smoke-history-live")
        // The live history smoke downloads a real sample; its support folder and
        // download directory are temporary, but the queue pump must run.
        DownloadStore.shared.isSmokeSession = smoke && !liveHistory
        let controller = MainWindowController()
        mainWindowController = controller
        controller.showWindow(nil)
        if !arguments.contains("--smoke") && !capture {
            DownloadStore.shared.resumeQueue()
        }
        if arguments.contains("--smoke") {
            GuidedBrowserController.shared.show()
        }
        if let capturePath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let ok = controller.debugCaptureBar(to: capturePath)
                print("BAR_CAPTURE \(ok ? "OK" : "FAIL") \(capturePath)")
                NSApp.terminate(nil)
            }
        }
        if let addCapturePath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let ok = controller.debugCaptureAddPanel(to: addCapturePath)
                print("ADD_CAPTURE \(ok ? "OK" : "FAIL") \(addCapturePath)")
                NSApp.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--smoke-launch") {
            runLaunchSmoke()
        } else if CommandLine.arguments.contains("--smoke-history") {
            runHistorySmoke()
        } else if liveHistory {
            runHistoryLiveSmoke()
        } else if CommandLine.arguments.contains("--smoke-images") {
            runImageSmoke()
        } else if CommandLine.arguments.contains("--smoke-popup") {
            runPopupSmoke()
        } else if CommandLine.arguments.contains("--smoke-blob") {
            runBlobSmoke()
        } else if CommandLine.arguments.contains("--smoke-pick") {
            runPickSmoke()
        } else if CommandLine.arguments.contains("--smoke-guided") {
            runGuidedSmoke()
        }
        if let index = CommandLine.arguments.firstIndex(of: "--smoke-url"),
           index + 1 < CommandLine.arguments.count {
            runGuidedURLSmoke(CommandLine.arguments[index + 1])
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            mainWindowController?.showWindow(nil)
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch url.scheme?.lowercased() {
            case "http", "https":
                if let controller = mainWindowController {
                    controller.enqueueAndToast(url.absoluteString)
                } else {
                    DownloadStore.shared.enqueue(url: url.absoluteString)
                }
            case "takeit":
                // takeit://open?url=<encoded media URL>
                let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                if let target = components?.queryItems?.first(where: { $0.name == "url" })?.value,
                   !target.isEmpty {
                    if let controller = mainWindowController {
                        controller.enqueueAndToast(target)
                    } else {
                        DownloadStore.shared.enqueue(url: target)
                    }
                }
            default:
                break
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DownloadStore.shared.shutdown()
        if let root = AppSettings.supportOverride {
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// A failed smoke still has to release the database, kill children and
    /// remove its temporary support folder.
    private func failSmoke() -> Never {
        DownloadStore.shared.shutdown()
        if let root = AppSettings.supportOverride {
            try? FileManager.default.removeItem(at: root)
        }
        exit(1)
    }

    /// Launch feedback end to end: adding a link from the main window and
    /// downloading a detected media both show a toast that dismisses itself.
    private func runLaunchSmoke() {
        var failed = false
        let store = DownloadStore.shared

        /// The smoke creates real queue entries; they must never outlive it.
        func removeTestJobs() {
            for job in store.jobs where job.url.hasPrefix("https://example.com/media/launch-") {
                store.remove(id: job.id)
            }
        }

        func finish() {
            removeTestJobs()
            print(failed ? "LAUNCH_SMOKE FAIL" : "LAUNCH_SMOKE OK")
            if failed {
                store.shutdown()
                if let root = AppSettings.supportOverride {
                    try? FileManager.default.removeItem(at: root)
                }
                exit(1)
            }
            NSApp.terminate(nil)
        }

        // Also clears the entries older runs of this smoke left behind.
        removeTestJobs()

        func fail(_ message: String) {
            failed = true
            print("LAUNCH_FAIL \(message)")
            finish()
        }

        guard let main = mainWindowController?.window else {
            fail("fenêtre principale absente")
            return
        }
        mainWindowController?.enqueueAndToast("https://example.com/media/launch-main.mp4")
        guard let toast = LaunchToast.visible(in: main) else {
            fail("aucun toast après l'ajout d'un lien")
            return
        }
        let mainOK = toast.titleText == "Téléchargement lancé"
            && toast.detailText == "example.com"
            && toast.debugHasSpinner
        print("LAUNCH_MAIN_TOAST \(mainOK) \(toast.titleText) | \(toast.detailText)")
        guard mainOK else {
            fail("toast principal inattendu")
            return
        }
        var fadeOK = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            fadeOK = (LaunchToast.visible(in: main)?.alphaValue ?? 0) > 0.9
            print("LAUNCH_MAIN_FADE \(fadeOK)")
        }
        self.waitUntil({ LaunchToast.visible(in: main) == nil }, timeout: 4) { dismissed in
            print("LAUNCH_MAIN_DISMISS \(dismissed)")
            guard dismissed, fadeOK else {
                fail("le toast principal ne s'affiche ou ne disparaît pas")
                return
            }

            let browser = GuidedBrowserController.shared
            browser.show()
            browser.debugLoad(html: """
            <html><head><title>Test lancement</title></head>
            <body><video src="/media/launch-test.mp4"></video></body></html>
            """)
            self.waitUntil({ browser.debugCandidates().contains { $0.url.hasSuffix("launch-test.mp4") } },
                           timeout: 6) { found in
                guard found else {
                    fail("média de test non détecté")
                    return
                }
                let buttonVisible = browser.debugCandidateDownloadVisible()
                print("LAUNCH_CANDIDATE_BUTTON \(buttonVisible)")
                guard buttonVisible else {
                    fail("bouton de téléchargement du média masqué")
                    return
                }
                browser.debugClickFirstCandidateDownload()
                self.waitUntil({ browser.debugToastVisible() }, timeout: 4) { shown in
                    let title = browser.debugToastTitle()
                    let guidedOK = shown && title == "Téléchargement lancé"
                    print("LAUNCH_GUIDED_TOAST \(guidedOK) \(title)")
                    guard guidedOK else {
                        fail("aucun toast dans le navigateur guidé")
                        return
                    }
                    self.waitUntil({ !browser.debugToastVisible() }, timeout: 4) { gone in
                        print("LAUNCH_GUIDED_DISMISS \(gone)")
                        if !gone { failed = true }
                        finish()
                    }
                }
            }
        }
    }

    /// History end to end: footer icons, real terminal transition, persistence,
    /// 30-day pruning, live retention label, guided fallback, re-download and
    /// removal. The support folder is temporary for smokes.
    private func runHistorySmoke() {
        var failed = false
        var completedFile: String?
        let store = DownloadStore.shared

        func removeTestJobs() {
            for job in store.jobs where job.url.hasPrefix("https://example.com/media/history-") {
                store.remove(id: job.id)
            }
        }

        func cleanup() {
            removeTestJobs()
            store.clearHistory()
            store.settings.historyRetentionDays = 0
            HistoryWindowController.shared.close()
            if let completedFile {
                try? FileManager.default.removeItem(atPath: completedFile)
            }
        }

        func finish() {
            cleanup()
            print(failed ? "HISTORY_SMOKE FAIL" : "HISTORY_SMOKE OK")
            if failed {
                failSmoke()
            }
            NSApp.terminate(nil)
        }

        func fail(_ message: String) {
            failed = true
            print("HISTORY_FAIL \(message)")
            finish()
        }

        cleanup()
        guard let main = mainWindowController else {
            fail("fenêtre principale absente")
            return
        }
        store.settings.historyRetentionDays = 0

        // Empty state first: the footer button must open a usable window.
        main.debugClickHistory()
        let emptyHistory = HistoryWindowController.shared
        let emptyOK = emptyHistory.debugIsVisible && emptyHistory.debugRowCount == 0
        print("HISTORY_EMPTY \(emptyOK) visible=\(emptyHistory.debugIsVisible)")
        guard emptyOK else {
            fail("l'état vide de l'historique ne s'ouvre pas")
            return
        }
        emptyHistory.close()

        _ = store.debugAddHistory(url: "https://example.com/media/history-recent.mp4",
                                  title: "Vidéo récente",
                                  finishedAt: Date().addingTimeInterval(-3600),
                                  pageURL: "https://example.com/watch/history")
        _ = store.debugAddHistory(url: "https://example.com/media/history-three-days.mp4",
                                  title: "Vidéo de trois jours",
                                  finishedAt: Date().addingTimeInterval(-3 * 86400),
                                  pageURL: "https://example.com/watch/history")
        let tooOld = store.debugAddHistory(url: "https://example.com/media/history-forty-days.mp4",
                                           title: "Vidéo ancienne",
                                           finishedAt: Date().addingTimeInterval(-40 * 86400),
                                           pageURL: "https://example.com/watch/history")

        store.settings.historyRetentionDays = 30
        let pruneOK = store.history.count == 2 && !store.history.contains { $0.id == tooOld }
        print("HISTORY_PRUNE \(pruneOK) count=\(store.history.count)")
        guard pruneOK else {
            fail("la purge des entrées de plus de 30 jours a échoué")
            return
        }

        // Exercise the same terminal transition used by yt-dlp, direct HTTP and
        // ffmpeg instead of only injecting synthetic history rows.
        guard let completed = store.debugCompleteJob(
            url: "https://example.com/media/history-real-finish.mp4",
            pageURL: "https://example.com/watch/history"
        ) else {
            fail("impossible de terminer un job de test")
            return
        }
        completedFile = completed.path
        let completionOK = store.history.first?.id == completed.id
            && store.history.first?.filePath == completed.path
            && FileManager.default.fileExists(atPath: completed.path)
        print("HISTORY_FINISH \(completionOK) count=\(store.history.count)")
        guard completionOK else {
            fail("le chemin de fin de téléchargement n'alimente pas l'historique")
            return
        }

        // Reload the real history.json in the isolated smoke support folder.
        store.debugPersistHistory()
        let persistedCount = store.history.count
        store.debugReloadHistory()
        let reloadOK = store.history.count == persistedCount
            && store.history.first?.id == completed.id
            && store.history.first?.cookie == nil
        print("HISTORY_RELOAD \(reloadOK) count=\(store.history.count)")
        guard reloadOK else {
            fail("l'historique n'est pas relu depuis history.json")
            return
        }

        let footer = main.debugFooterSymbols()
        let footerOK = footer == ["xmark.circle", "arrow.clockwise"]
        print("HISTORY_FOOTER \(footerOK) \(footer)")
        guard footerOK else {
            fail("icônes de pied de page inattendues")
            return
        }

        // The footer X clears the queue only; history must survive it.
        var finishedQueueJob = MediaJob(url: "https://example.com/media/history-queue.mp4")
        finishedQueueJob.status = .finished
        finishedQueueJob.filePath = "/tmp/takeit-history-queue.mp4"
        store.jobs.insert(finishedQueueJob, at: 0)
        let historyBeforeClear = store.history.count
        main.debugClickClearFinished()
        let clearOK = !store.jobs.contains { $0.id == finishedQueueJob.id }
            && store.history.count == historyBeforeClear
        print("HISTORY_CLEAR_QUEUE \(clearOK) history=\(store.history.count)")
        guard clearOK else {
            fail("vider la file a supprimé l'historique")
            return
        }

        var queuedClearJob = MediaJob(url: "https://example.com/media/history-clear-all.mp4")
        queuedClearJob.status = .queued
        store.jobs.insert(queuedClearJob, at: 0)
        store.banner = "Lien invalide : test"
        let historyBeforeClearAll = store.history.count
        store.clearAll()
        let clearAllOK = store.jobs.isEmpty
            && store.history.count == historyBeforeClearAll
            && store.banner == nil
        print("HISTORY_CLEAR_ALL \(clearAllOK) jobs=\(store.jobs.count) history=\(store.history.count)")
        guard clearAllOK else {
            fail("la croix Tout supprimer n'a pas vidé la file proprement")
            return
        }

        // The Preferences menu offers all five retention choices and applies one.
        guard let settings = (NSApp.delegate as? AppDelegate)?.debugOpenSettings() else {
            fail("fenêtre de réglages absente")
            return
        }
        settings.debugSelectHistoryRetention(days: 0)
        let indefiniteNoteOK = settings.debugHistoryNoteText.lowercased().contains("indéfiniment")
        let settingsOK = settings.debugHistoryRetentionCount == HistoryPolicy.options.count
            && settings.debugSelectHistoryRetention(days: 15)
            && store.settings.historyRetentionDays == 15
            && settings.debugHistoryRetentionTitle == "15 jours"
            && settings.debugHistoryNoteText.contains("15 jours")
            && indefiniteNoteOK
            && AppSettings.load().historyRetentionDays == 15
        print("HISTORY_SETTINGS \(settingsOK) items=\(settings.debugHistoryRetentionCount) title=\(settings.debugHistoryRetentionTitle)")
        settings.close()
        store.settings.historyRetentionDays = 30
        guard settingsOK else {
            fail("le réglage de conservation de l'historique ne fonctionne pas")
            return
        }

        main.debugClickHistory()
        let history = HistoryWindowController.shared
        self.waitUntil({ history.debugIsVisible && history.debugRowCount == 3 }, timeout: 4) { shown in
            let retentionOK = history.debugRetentionText.contains("30 jours")
            print("HISTORY_WINDOW \(shown) rows=\(history.debugRowCount) retention=\(history.debugRetentionText)")
            guard shown, retentionOK else {
                fail("la fenêtre d'historique n'affiche pas les entrées attendues")
                return
            }

            let guidedOK = history.debugHasFirstRowButton(tooltip: "Ouvrir la page d'origine dans l'extraction guidée")
            print("HISTORY_GUIDED_BUTTON \(guidedOK)")
            guard guidedOK else {
                fail("le bouton d'extraction guidée manque dans la ligne")
                return
            }

            let before = store.jobs.count
            let clicked = history.debugClickFirstRowButton(tooltip: "Relancer ce téléchargement")
            let queued = store.jobs.filter { $0.status == .queued }
            let redownloaded = queued.first { $0.url.hasPrefix("https://example.com/media/history-") }
            let toast = LaunchToast.visible(in: history.window)
            let toastOK = toast?.titleText == "Téléchargement lancé" && toast?.detailText == "example.com"
            let redownloadOK = clicked && store.jobs.count == before + 1 && redownloaded != nil && toastOK
            print("HISTORY_REDOWNLOAD \(redownloadOK) clicked=\(clicked) jobs=\(store.jobs.count) toast=\(toastOK)")
            guard redownloadOK else {
                fail("la relance depuis l'historique n'a pas créé de job")
                return
            }

            let removedID = history.debugFirstID
            let removedByButton = history.debugClickFirstRowButton(tooltip: "Retirer de l'historique (le fichier est conservé)")
            let removeOK = removedByButton
                && store.history.count == 2
                && !store.history.contains { $0.id == removedID }
            print("HISTORY_REMOVE \(removeOK) count=\(store.history.count)")
            guard removeOK else {
                fail("la suppression d'une entrée d'historique a échoué")
                return
            }

            // Changing retention while the window is open must refresh the
            // footer even when no entry is old enough to prune.
            guard let liveSettings = (NSApp.delegate as? AppDelegate)?.debugOpenSettings() else {
                fail("fenêtre de réglages absente")
                return
            }
            liveSettings.debugSelectHistoryRetention(days: 15)
            self.waitUntil({ history.debugRetentionText.contains("15 jours") }, timeout: 2) { updated in
                print("HISTORY_RETENTION_LIVE \(updated) retention=\(history.debugRetentionText)")
                liveSettings.debugSelectHistoryRetention(days: 30)
                liveSettings.close()
                guard updated else {
                    fail("le libellé de conservation ne se met pas à jour")
                    return
                }
                finish()
            }
        }
    }

    /// Real end-to-end re-download: a small public MP4 is fetched through the
    /// normal queue after clicking the history row, then recorded again.
    private func runHistoryLiveSmoke() {
        var failed = false
        let store = DownloadStore.shared
        let testURL = "https://download.samplelib.com/mp4/sample-5s.mp4"
        let downloadDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TakeItLiveHistory-\(UUID().uuidString)", isDirectory: true)
        var downloadedFiles: [String] = []

        func cleanup() {
            for job in store.jobs {
                if let path = job.filePath, !downloadedFiles.contains(path) {
                    downloadedFiles.append(path)
                }
                store.remove(id: job.id)
            }
            store.clearHistory()
            HistoryWindowController.shared.close()
            for path in downloadedFiles {
                try? FileManager.default.removeItem(atPath: path)
            }
            try? FileManager.default.removeItem(at: downloadDir)
        }

        func finish() {
            cleanup()
            print(failed ? "HISTORY_LIVE_SMOKE FAIL" : "HISTORY_LIVE_SMOKE OK")
            if failed {
                failSmoke()
            }
            NSApp.terminate(nil)
        }

        func fail(_ message: String) {
            failed = true
            print("HISTORY_LIVE_FAIL \(message)")
            finish()
        }

        cleanup()
        try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        guard let main = mainWindowController else {
            fail("fenêtre principale absente")
            return
        }
        store.settings.downloadDirectory = downloadDir.path
        store.settings.openWhenDone = false
        store.settings.askForQuality = false
        store.settings.maxHeight = 0

        let seeded = store.debugAddHistory(url: testURL, title: "Sample historique", finishedAt: Date())
        main.debugClickHistory()
        let history = HistoryWindowController.shared
        self.waitUntil({ history.debugIsVisible && history.debugRowCount == 1 }, timeout: 4) { shown in
            guard shown else {
                fail("la fenêtre d'historique ne s'ouvre pas")
                return
            }
            guard history.debugClickFirstRowButton(tooltip: "Relancer ce téléchargement") else {
                fail("bouton de relance introuvable")
                return
            }
            self.waitUntil({
                store.jobs.contains {
                    $0.url == testURL && ($0.status == .finished || $0.status == .failed)
                }
            }, timeout: 120) { done in
                guard done, let job = store.jobs.first(where: { $0.url == testURL }) else {
                    fail("le téléchargement réel n'a pas terminé")
                    return
                }
                if let path = job.filePath { downloadedFiles.append(path) }
                let fileOK = job.status == .finished
                    && (job.filePath.map { FileManager.default.fileExists(atPath: $0) } ?? false)
                let entries = store.history.filter { $0.url == testURL }
                let entryOK = entries.count == 2
                    && entries.contains { $0.id == job.id && $0.filePath == job.filePath }
                print("HISTORY_LIVE_DOWNLOAD \(fileOK) status=\(job.status.rawValue) file=\(job.filePath ?? "nil")")
                print("HISTORY_LIVE_ENTRY \(entryOK) seeded=\(seeded) count=\(entries.count)")
                if !fileOK || !entryOK { failed = true }
                finish()
            }
        }
    }

    private func runGuidedSmoke() {
        let html = """
        <html><head><title>Page de test Take It</title></head>
        <body>
          <h1>Test</h1>
          <video src="/media/clip.mp4" controls></video>
          <video src="/videoplayback?mime=video%2Fmp4&amp;dur=10" controls></video>
          <a href="/stream/live.m3u8">Flux direct</a>
          <script>fetch('/stream/from-fetch.m3u8').catch(function(){});</script>
          <iframe srcdoc="&lt;video src='/media/iframe-clip.webm'&gt;&lt;/video&gt;"></iframe>
        </body></html>
        """
        GuidedBrowserController.shared.debugLoad(html: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            let candidates = GuidedBrowserController.shared.debugCandidates()
            print(GuidedBrowserController.shared.debugMetrics())
            print("GUIDED_CANDIDATES \(candidates.count)")
            for candidate in candidates.sorted(by: { $0.url < $1.url }) {
                print("CANDIDATE \(candidate.typeLabel) \(candidate.originLabel) \(candidate.url)")
            }
            NSApp.terminate(nil)
        }
    }

    private func runPickSmoke() {
        let html = """
        <html><head><title>Test sélection</title></head>
        <body style="background:#111;color:#eee;font-family:-apple-system">
          <h1>Page de test</h1>
          <video src="/media/precise-video.mp4" width="420" controls></video>
        </body></html>
        """
        GuidedBrowserController.shared.debugLoad(html: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            GuidedBrowserController.shared.debugSimulatePick()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
            print("PICK_STATUS \(GuidedBrowserController.shared.debugStatus())")
            let picks = GuidedBrowserController.shared.debugCandidates().filter { $0.originLabel == "sélection" }
            print("PICK_CANDIDATES \(picks.count)")
            for pick in picks { print("PICK_CANDIDATE \(pick.url)") }
            NSApp.terminate(nil)
        }
    }

    /// Polls until `condition` is true or the timeout expires, then reports
    /// whether it was actually met. A timeout must never look like success.
    private func waitUntil(_ condition: @escaping () -> Bool,
                           timeout: TimeInterval,
                           then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func poll() {
            if condition() {
                then(true)
            } else if Date() >= deadline {
                then(false)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
            }
        }
        poll()
    }

    /// Image export end to end: pictures are detected (srcset and lazy ones too,
    /// data: and duplicates ignored), the toolbar button opens the panel, every
    /// picture is selected and the download saves real files while rejecting an
    /// HTML answer.
    private func runImageSmoke() {
        let html = """
        <html><head><title>Test images</title></head>
        <body style="background:#111;color:#eee;font-family:-apple-system">
          <h1>Galerie</h1>
          <img src="/images/one.png" width="120" height="80" alt="Une">
          <img src="/images/one.png" alt="Doublon">
          <img srcset="/images/large.jpg 1280w" alt="Srcset">
          <img data-src="https://www.apple.com/favicon.ico" alt="Icone">
          <img src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7" alt="Inline">
        </body></html>
        """
        let browser = GuidedBrowserController.shared
        browser.debugLoad(html: html)
        var failed = false

        func finish() {
            print(failed ? "IMAGE_SMOKE FAIL" : "IMAGE_SMOKE OK")
            if failed {
                failSmoke()
            }
            // Screenshot helper: keep the real panel on screen for README shots.
            if let hold = ProcessInfo.processInfo.environment["TAKEIT_SCREENSHOT_HOLD"],
               let seconds = Double(hold), seconds > 0 {
                RunLoop.current.run(until: Date().addingTimeInterval(seconds))
            }
            NSApp.terminate(nil)
        }

        func fail(_ message: String) {
            failed = true
            print("IMAGE_FAIL \(message)")
            finish()
        }

        self.waitUntil({ browser.debugImageCount() == 3 }, timeout: 8) { detected in
            guard detected else {
                fail("détection count=\(browser.debugImageCount()) urls=\(browser.debugImageURLs())")
                return
            }
            let urls = browser.debugImageURLs()
            let expected = ["/images/one.png", "/images/large.jpg", "https://www.apple.com/favicon.ico"]
            let complete = urls.count == 3 && expected.allSatisfy { suffix in
                urls.contains { $0.hasSuffix(suffix) }
            }
            let ok = complete && !urls.contains { $0.hasPrefix("data:") }
            let badge = browser.debugImagesButtonBadge()
            let tip = browser.debugImagesButtonTooltip()
            let badgeOK = badge == 3 && browser.debugImagesCountVisible() && tip.contains("3")
            print("IMAGE_DETECTED \(ok) \(urls)")
            print("IMAGE_BADGE \(badgeOK) count=\(badge) tip=\(tip)")
            guard ok, badgeOK else {
                fail("liste ou pastille inattendue")
                return
            }

            browser.debugClickImagesButton()
            self.waitUntil({
                browser.debugImagesWindowVisible() && browser.debugImageTileCount() == 3
            }, timeout: 5) { shown in
                print("IMAGE_WINDOW \(shown) tiles=\(browser.debugImageTileCount()) selected=\(browser.debugImageSelectedCount())")
                guard shown, browser.debugImageSelectedCount() == 3 else {
                    fail("panneau non affiché")
                    return
                }

                // Real previews must load, not just placeholders.
                self.waitUntil({ browser.debugImageThumbnailCount() >= 1 }, timeout: 10) { preview in
                    print("IMAGE_THUMBNAIL \(preview) \(browser.debugImageThumbnailCount())")
                    guard preview else {
                        fail("aucune vignette chargée")
                        return
                    }

                    // Clicking a tile deselects its picture.
                    browser.debugToggleImageTile("favicon.ico")
                    let title = browser.debugImageDownloadButtonTitle()
                    print("IMAGE_TOGGLE \(browser.debugImageSelectedCount()) \(title)")
                    guard browser.debugImageSelectedCount() == 2, title.contains("(2)") else {
                        fail("désélection impossible")
                        return
                    }

                    // A picture added while the panel is open joins, selected.
                    browser.debugRun("var img = document.createElement('img'); img.src = '/images/four.gif'; document.body.appendChild(img);")
                    self.waitUntil({
                        browser.debugImageCount() == 4 && browser.debugImageTileCount() == 4
                    }, timeout: 6) { added in
                        print("IMAGE_ADDED \(added) count=\(browser.debugImageCount()) selected=\(browser.debugImageSelectedCount())")
                        guard added, browser.debugImageSelectedCount() == 3 else {
                            fail("image ajoutée absente ou non sélectionnée")
                            return
                        }
                        let addedBadge = browser.debugImagesButtonBadge()
                        print("IMAGE_BADGE_ADDED \(addedBadge == 4) \(addedBadge)")
                        guard addedBadge == 4 else {
                            fail("pastille non mise à jour")
                            return
                        }
                        browser.debugToggleImageTile("favicon.ico")
                        guard browser.debugImageSelectedCount() == 4 else {
                            fail("resélection impossible")
                            return
                        }

                        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
                            .appendingPathComponent("takeit-images-\(UUID().uuidString)", isDirectory: true)
                        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        browser.debugSetImageDownloadDirectory(directory)
                        browser.debugClickImageDownload()
                        // 1 real picture, 3 HTML answers that must be refused.
                        self.waitUntil({
                            !browser.debugImageIsDownloading()
                                && browser.debugImageDownloadSummary() == "1 3"
                        }, timeout: 45) { downloaded in
                            let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
                            var biggest = 0
                            for file in files {
                                let path = directory.appendingPathComponent(file).path
                                if let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                                   let number = attributes[.size] as? NSNumber {
                                    biggest = max(biggest, number.intValue)
                                }
                            }
                            let hasIcon = files.contains { $0.lowercased().hasSuffix(".ico") }
                            let ok = downloaded && hasIcon && biggest > 1000
                            print("IMAGE_DOWNLOAD \(browser.debugImageDownloadSummary()) files=\(files) biggest=\(biggest)")
                            if !ok { failed = true }
                            try? FileManager.default.removeItem(at: directory)

                            // Closing and reopening must keep the selection.
                            browser.debugCloseImagesWindow()
                            self.waitUntil({ !browser.debugImagesWindowVisible() }, timeout: 3) { hidden in
                                guard hidden else {
                                    fail("panneau non fermé")
                                    return
                                }
                                browser.debugClickImagesButton()
                                self.waitUntil({
                                    browser.debugImagesWindowVisible()
                                        && browser.debugImageTileCount() == 4
                                        && browser.debugImageSelectedCount() == 4
                                }, timeout: 5) { reopened in
                                    print("IMAGE_REOPEN \(reopened) tiles=\(browser.debugImageTileCount()) selected=\(browser.debugImageSelectedCount())")
                                    guard reopened else {
                                        fail("panneau non rouvert")
                                        return
                                    }

                                    // A new page starts fresh: a picture seen before
                                    // is selected again, not left unchecked.
                                    browser.debugToggleImageTile("one.png")
                                    guard browser.debugImageSelectedCount() == 3 else {
                                        fail("désélection après réouverture")
                                        return
                                    }
                                    browser.debugLoad(html: "<html><head><title>Deuxième page</title></head><body><img src='/images/one.png'></body></html>")
                                    self.waitUntil({
                                        browser.debugImageCount() == 1
                                            && browser.debugImageTileCount() == 1
                                            && browser.debugImageSelectedCount() == 1
                                    }, timeout: 6) { navigated in
                                        print("IMAGE_NAVIGATION \(navigated) count=\(browser.debugImageCount()) selected=\(browser.debugImageSelectedCount())")
                                        let navBadge = browser.debugImagesButtonBadge()
                                        print("IMAGE_BADGE_NAVIGATION \(navBadge == 1) \(navBadge)")
                                        if !navigated || navBadge != 1 { failed = true }
                                        finish()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Pop-up policy end to end: a user-clicked link is never blocked, a
    /// scripted window respects the setting, the pop-up loads its URL, media
    /// reaches the list, closing/reopening is clean and the limit holds.
    private func runPopupSmoke() {
        let page = """
        <html><head><title>Test pop-up</title></head>
        <body style="background:#111;color:#eee;font-family:-apple-system"><h1>Test pop-up</h1>
          <a id="user-link" href="https://example.com/player/user-link.html" target="_blank">Ouvrir</a>
        </body></html>
        """
        GuidedBrowserController.shared.show()
        GuidedBrowserController.shared.debugLoad(html: page)
        let state = PopupSmokeState()
        var failed = false

        func finish() {
            GuidedBrowserController.shared.popupBlockingOverride = nil
            let ok = !failed && state.blocked && state.userLink && state.allowed
                && state.visible && state.background && state.loaded && state.sniffer
                && state.message && state.direct && state.directBlocked
                && state.directLimit && state.closed
                && state.mainClosed && state.reopened && state.reopenedPopup
                && state.closedAgain && state.limit
            print(ok ? "POPUP_SMOKE OK" : "POPUP_SMOKE FAIL")
            if ok {
                NSApp.terminate(nil)
            } else {
                failSmoke()
            }
        }

        func wait(_ label: String,
                  _ timeout: TimeInterval,
                  _ condition: @escaping () -> Bool,
                  then: @escaping () -> Void) {
            self.waitUntil(condition, timeout: timeout) { met in
                guard met else {
                    failed = true
                    print("POPUP_TIMEOUT \(label) | title=\(GuidedBrowserController.shared.debugTitle()) address=\(GuidedBrowserController.shared.debugAddress()) | \(GuidedBrowserController.shared.debugStatus())")
                    finish()
                    return
                }
                then()
            }
        }

        let browser = GuidedBrowserController.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // The DOM must be parsed before the link can be clicked: on a cold
            // WebKit process the URL alone can appear before the title does.
            wait("page", 5, {
                browser.debugAddress().contains("example.com")
                    && browser.debugTitle() == "Test pop-up"
            }) {
                browser.popupBlockingOverride = true

                // A link the user clicked is navigation: never blocked, real window.
                browser.debugRun("document.getElementById('user-link').click()")
                wait("userLink", 3, {
                    browser.debugPopupCount() == 1
                        && browser.debugPopupVisibleCount() == 1
                        && browser.debugPopupFinishedLoading()
                        && browser.debugPopupIsKey()
                }) {
                    let status = browser.debugStatus()
                    state.userLink = !status.contains("Pop-up bloqué") && browser.debugPopupIsKey()
                    print("POPUP_USER_LINK \(state.userLink) KEY \(browser.debugPopupIsKey()) \(status)")
                    browser.debugClosePopups()
                    wait("userLinkClosed", 2, {
                        browser.debugPopupCount() == 0 && browser.debugPopupVisibleCount() == 0
                    }) {
                        // A scripted window must stay blocked while the option is on.
                        browser.debugRun("window.open('https://example.com/player/popup.html','_blank')")
                        // Wait for the refusal note itself: a would-be window needs
                        // time to reach the delegate, and only the note proves it was refused.
                        wait("blocked", 2, {
                            browser.debugPopupCount() == 0
                                && browser.debugStatus().contains("Pop-up bloqué")
                        }) {
                            state.blocked = browser.debugPopupCount() == 0
                            print("POPUP_BLOCKED \(browser.debugPopupCount()) \(browser.debugStatus())")

                            browser.popupBlockingOverride = false
                            browser.debugRun("window.open('https://example.com/','_blank')")
                            wait("allowed", 3, {
                                browser.debugPopupCount() >= 1
                                    && browser.debugPopupVisibleCount() >= 1
                                    && browser.debugPopupFinishedLoading()
                            }) {
                                let allowed = browser.debugPopupCount()
                                let visible = browser.debugPopupVisibleCount()
                                state.allowed = allowed == 1
                                state.visible = visible == 1
                                state.background = !browser.debugPopupIsKey()
                                print("POPUP_ALLOWED \(allowed) VISIBLE \(visible) BACKGROUND \(state.background)")

                                wait("loaded", 3, {
                                    browser.debugPopupURL().contains("example.com")
                                        && browser.debugPopupFinishedLoading()
                                }) {
                                    state.loaded = browser.debugPopupURL().contains("example.com")
                                    print("POPUP_LOADED \(state.loaded) \(browser.debugPopupURL())")
                                    browser.debugPopupEvaluate("typeof window.__takeit") { value in
                                        state.sniffer = (value as? String) == "object"
                                        print("POPUP_SNIFFER \(state.sniffer) \(value ?? "nil")")
                                    }
                                    browser.debugPopupInjectVideo()
                                    wait("media", 2, {
                                        browser.debugHasCandidate("popup-test.mp4") && state.sniffer
                                    }) {
                                        state.message = browser.debugHasCandidate("popup-test.mp4")
                                        print("POPUP_MEDIA \(state.message) SNIFFER \(state.sniffer)")

                                        browser.debugPopupLoadMedia()
                                        wait("direct", 2, { browser.debugHasCandidate("direct-popup.mp4") }) {
                                            state.direct = browser.debugHasCandidate("direct-popup.mp4")
                                            print("POPUP_DIRECT_MEDIA \(state.direct)")

                                            browser.debugClosePopups()
                                            wait("closed", 2, {
                                                browser.debugPopupCount() == 0
                                                    && browser.debugPopupVisibleCount() == 0
                                            }) {
                                                state.closed = true
                                                print("POPUP_CLOSED \(state.closed)")

                                                // A pop-up must not survive the guided window.
                                                browser.debugRun("window.open('https://example.com/player/life.html','_blank')")
                                                wait("lifePopup", 3, {
                                                    browser.debugPopupCount() == 1
                                                        && browser.debugPopupVisibleCount() == 1
                                                }) {
                                                    browser.debugCloseWindow()
                                                    wait("mainClosed", 2, {
                                                        !browser.debugWindowVisible()
                                                            && browser.debugPopupCount() == 0
                                                            && browser.debugPopupVisibleCount() == 0
                                                    }) {
                                                        state.mainClosed = true
                                                        print("POPUP_MAIN_CLOSED \(state.mainClosed)")

                                                        browser.show()
                                                        browser.debugLoad(html: "<html><head><title>Test pop-up</title></head><body></body></html>")
                                                        wait("reopened", 3, {
                                                            browser.debugWindowVisible()
                                                                && browser.debugAddress().contains("example.com")
                                                        }) {
                                                            state.reopened = true
                                                            browser.debugRun("window.open('https://example.com/player/again.html','_blank')")
                                                            wait("reopenedPopup", 3, {
                                                                browser.debugPopupCount() == 1
                                                                    && browser.debugPopupVisibleCount() == 1
                                                            }) {
                                                                state.reopenedPopup = true
                                                                print("POPUP_REOPEN \(state.reopened) \(state.reopenedPopup)")

                                                                browser.debugClosePopups()
                                                                wait("closedAgain", 2, {
                                                                    browser.debugPopupCount() == 0
                                                                        && browser.debugPopupVisibleCount() == 0
                                                                }) {
                                                                    state.closedAgain = true
                                                                    print("POPUP_CLOSED_AGAIN \(state.closedAgain)")

                                                                    // The extra windows must be refused with a clear note.
                                                                    let extra = PopupWindowController.maximum + 2
                                                                    browser.debugRun("for (var i = 0; i < \(extra); i++) { window.open('about:blank','_blank') }")
                                                                    wait("limit", 3, {
                                                                        browser.debugPopupCount() == PopupWindowController.maximum
                                                                            && browser.debugStatus().contains("Limite de \(PopupWindowController.maximum)")
                                                                    }) {
                                                                        let status = browser.debugStatus()
                                                                        state.limit = status.contains("Limite de \(PopupWindowController.maximum)")
                                                                        print("POPUP_LIMIT \(browser.debugPopupCount()) NOTE \(state.limit) \(status)")

                                                                        // A direct media URL is captured even at the window limit.
                                                                        browser.debugRun("window.open('https://example.com/media/direct-limit.mp4','_blank')")
                                                                        wait("directLimit", 2, {
                                                                            browser.debugHasCandidate("direct-limit.mp4")
                                                                        }) {
                                                                            state.directLimit = browser.debugHasCandidate("direct-limit.mp4")
                                                                                && browser.debugPopupCount() == PopupWindowController.maximum
                                                                            print("POPUP_DIRECT_LIMIT \(state.directLimit) \(browser.debugPopupCount())")
                                                                            browser.debugClosePopups()
                                                                            wait("limitClosed", 2, {
                                                                                browser.debugPopupCount() == 0
                                                                                    && browser.debugPopupVisibleCount() == 0
                                                                            }) {
                                                                                // A direct media URL is captured while pop-ups are blocked too.
                                                                                browser.popupBlockingOverride = true
                                                                                browser.debugRun("window.open('https://example.com/media/direct-blocked.mp4','_blank')")
                                                                                wait("directBlocked", 2, {
                                                                                    browser.debugHasCandidate("direct-blocked.mp4")
                                                                                }) {
                                                                                    state.directBlocked = browser.debugHasCandidate("direct-blocked.mp4")
                                                                                        && browser.debugPopupCount() == 0
                                                                                    print("POPUP_DIRECT_BLOCKED \(state.directBlocked) \(browser.debugPopupCount())")
                                                                                    browser.popupBlockingOverride = false
                                                                                    finish()
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A player exposing only a blob: URL must resolve to the sniffed manifest.
    private func runBlobSmoke() {
        let html = """
        <html><head><title>Test blob</title></head>
        <body style="background:#111;color:#eee;font-family:-apple-system">
          <h1>Lecteur MSE</h1>
          <video id="player" src="blob:https://example.com/9d1e7f" width="420" controls></video>
          <script>fetch('/stream/content.m3u8').catch(function(){});</script>
        </body></html>
        """
        GuidedBrowserController.shared.debugLoad(html: html)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            GuidedBrowserController.shared.debugSimulatePick()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
            let picks = GuidedBrowserController.shared.debugCandidates().filter { $0.originLabel == "sélection" }
            print("BLOB_STATUS \(GuidedBrowserController.shared.debugStatus())")
            print("BLOB_CANDIDATES \(picks.count)")
            for pick in picks { print("BLOB_CANDIDATE \(pick.url)") }
            NSApp.terminate(nil)
        }
    }

    private func runGuidedURLSmoke(_ url: String) {
        GuidedBrowserController.shared.show(initialURL: url)
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
            let candidates = GuidedBrowserController.shared.debugCandidates()
            print(GuidedBrowserController.shared.debugMetrics())
            print("URL_STATUS \(GuidedBrowserController.shared.debugStatus())")
            print("URL_PAGE \(GuidedBrowserController.shared.debugTitle()) | \(GuidedBrowserController.shared.debugAddress())")
            let imageCount = GuidedBrowserController.shared.debugImageCount()
            let badge = GuidedBrowserController.shared.debugImagesButtonBadge()
            print("URL_IMAGES \(imageCount)")
            print("URL_BADGE \(badge == imageCount) badge=\(badge) images=\(imageCount)")
            print("URL_CANDIDATES \(candidates.count)")
            if let first = candidates.first {
                print("URL_CANDIDATE_TITLE \(first.pageTitle ?? "")")
            }
            for candidate in candidates.prefix(10) {
                print("URL_CANDIDATE \(candidate.typeLabel) \(candidate.originLabel) \(candidate.url)")
            }
            if let hold = ProcessInfo.processInfo.environment["TAKEIT_SCREENSHOT_IMAGES"],
               !hold.isEmpty {
                GuidedBrowserController.shared.debugOpenImages()
                if let seconds = Double(hold), seconds > 0 {
                    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
                }
            }
            NSApp.terminate(nil)
        }
    }

    @objc func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController()
        }
        settingsController?.reload()
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Smoke-only access to the settings window without exposing its storage.
    func debugOpenSettings() -> SettingsWindowController? {
        openSettings()
        return settingsController
    }

    @objc func openGuided() {
        GuidedBrowserController.shared.show()
    }

    @objc func openHistory() {
        HistoryWindowController.shared.show()
    }

    @objc func openDownloadFolder() {
        DownloadStore.shared.openDownloadFolder()
    }

    @objc func addURL() {
        mainWindowController?.showWindow(nil)
        mainWindowController?.focusURLField()
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        // Application
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "À propos de Take It",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Réglages…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Masquer Take It", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quitter Take It", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // Fichier
        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "Fichier")
        let addItem = NSMenuItem(title: "Ajouter une URL…", action: #selector(addURL), keyEquivalent: "n")
        addItem.target = self
        fileMenu.addItem(addItem)
        let guidedItem = NSMenuItem(title: "Extraction guidée", action: #selector(openGuided), keyEquivalent: "b")
        guidedItem.keyEquivalentModifierMask = [.command, .shift]
        guidedItem.target = self
        fileMenu.addItem(guidedItem)
        let historyItem = NSMenuItem(title: "Historique", action: #selector(openHistory), keyEquivalent: "y")
        historyItem.target = self
        fileMenu.addItem(historyItem)
        let folderItem = NSMenuItem(title: "Ouvrir le dossier de téléchargement",
                                    action: #selector(openDownloadFolder),
                                    keyEquivalent: "o")
        folderItem.keyEquivalentModifierMask = [.command, .shift]
        folderItem.target = self
        fileMenu.addItem(folderItem)
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu

        // Édition
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Édition")
        editMenu.addItem(withTitle: "Annuler", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Rétablir", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Couper", action: NSSelectorFromString("cut:"), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copier", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Coller", action: NSSelectorFromString("paste:"), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Tout sélectionner", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        editItem.submenu = editMenu

        // Fenêtre
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Fenêtre")
        windowMenu.addItem(withTitle: "Réduire", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
