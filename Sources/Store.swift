import Foundation
import AppKit

final class DownloadStore {
    static let shared = DownloadStore()

    /// Called on the main thread whenever observable state changes.
    var onChange: (() -> Void)?
    /// Called on the main thread when the download history changes.
    var onHistoryChange: (() -> Void)?
    /// Smoke runs must never start or disturb the user's real queue.
    var isSmokeSession = false

    var jobs: [MediaJob] = [] {
        didSet { scheduleSave(); notify() }
    }
    /// Successful downloads, kept separately from the active/finished queue.
    private(set) var history: [MediaJob] = []
    var settings: AppSettings = AppSettings.load() {
        didSet {
            settings.save()
            if oldValue.historyRetentionDays != settings.historyRetentionDays {
                pruneHistory()
            }
            notify()
        }
    }
    var banner: String? {
        didSet { notify() }
    }

    private final class Work {
        var process: LineProcess?
        var direct: DirectDownload?
        var cancelled = false
        var timedOut = false
        var directTried = false
        var manifestTried = false
        var cookieFiles: [URL] = []
        var watchdog: DispatchWorkItem?
        var lastProgressAt = Date.distantPast
    }

    private final class Capture {
        private var stdoutLines: [String] = []
        private var errorLines: [String] = []
        private var filePath: String?
        private let lock = NSLock()

        func set(path: String) { lock.lock(); filePath = path; lock.unlock() }
        func append(stdout line: String) {
            guard !line.isEmpty else { return }
            lock.lock()
            stdoutLines.append(line)
            lock.unlock()
        }
        func append(error line: String) {
            guard !line.isEmpty else { return }
            lock.lock()
            errorLines.append(line)
            if errorLines.count > 40 { errorLines.removeFirst() }
            lock.unlock()
        }
        func snapshot() -> (stdout: String, path: String?, errors: [String]) {
            lock.lock()
            defer { lock.unlock() }
            return (stdoutLines.joined(separator: "\n"), filePath, errorLines)
        }
    }

    private var work: [UUID: Work] = [:]
    private var generations: [UUID: Int] = [:]
    private var probeWatchdogs: [UUID: DispatchWorkItem] = [:]
    private var saveWorkItem: DispatchWorkItem?
    private var historySaveItem: DispatchWorkItem?

    private init() {
        // Cookie files are session material: nothing may survive a previous launch.
        if let files = try? FileManager.default.contentsOfDirectory(at: Self.sessionDirectory,
                                                                    includingPropertiesForKeys: nil) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        loadQueue()
        loadHistory()
    }

    // MARK: - Public API

    @discardableResult
    func enqueue(url raw: String,
                 pageURL: String? = nil,
                 pageTitle: String? = nil,
                 referer: String? = nil,
                 cookie: String? = nil,
                 userAgent: String? = nil,
                 audioOnly: Bool? = nil) -> UUID? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = Self.normalize(trimmed) else {
            banner = "Lien invalide : \(raw)"
            return nil
        }
        var job = MediaJob(url: normalized.absoluteString)
        job.pageURL = pageURL
        job.pageTitle = pageTitle
        job.referer = referer ?? pageURL
        job.cookie = cookie
        job.userAgent = userAgent ?? settings.userAgent
        job.audioOnly = audioOnly ?? settings.audioOnly
        job.audioFormat = settings.audioFormat
        job.forceMP4 = settings.forceMP4
        jobs.insert(job, at: 0)
        banner = nil
        pump()
        return job.id
    }

    func start(id: UUID) {
        guard let index = index(of: id) else { return }
        if jobs[index].status == .needsQuality {
            startDownload(id: id)
            return
        }
        jobs[index].status = .queued
        jobs[index].error = nil
        jobs[index].finishedAt = nil
        pump()
    }

    func setHeight(_ id: UUID, _ height: Int) {
        guard let index = index(of: id) else { return }
        // 0 means "best within the configured cap", which is the default state.
        jobs[index].selectedHeight = height == 0 ? nil : height
    }

    func cancel(id: UUID) {
        guard let index = index(of: id) else { return }
        nextGeneration(id)
        work[id]?.cancelled = true
        work[id]?.process?.terminate()
        work[id]?.direct?.cancel()
        jobs[index].status = .cancelled
        jobs[index].speed = ""
        jobs[index].eta = ""
        jobs[index].finishedAt = Date()
        cleanup(id)
        pump()
    }

    func retry(id: UUID) {
        guard let index = index(of: id) else { return }
        nextGeneration(id)
        jobs[index].status = .queued
        jobs[index].error = nil
        jobs[index].progress = 0
        jobs[index].filePath = nil
        jobs[index].finishedAt = nil
        cleanup(id)
        work[id] = Work()
        pump()
    }

    func remove(id: UUID) {
        nextGeneration(id)
        work[id]?.cancelled = true
        work[id]?.process?.terminate()
        work[id]?.direct?.cancel()
        cleanup(id)
        jobs.removeAll { $0.id == id }
        pump()
    }

    func clearFinished() {
        jobs.removeAll { $0.status.isFinished }
    }

    /// Empties the queue, stopping any active work. Files already on disk and
    /// the download history are intentionally kept.
    func clearAll() {
        for job in jobs {
            nextGeneration(job.id)
            work[job.id]?.cancelled = true
            work[job.id]?.process?.terminate()
            work[job.id]?.direct?.cancel()
            cleanup(job.id)
        }
        banner = nil
        jobs.removeAll()
        pump()
    }

    // MARK: - History

    /// Re-download a finished file from history. Session cookies are not part
    /// of history, so a site that requires a login may need the guided browser.
    @discardableResult
    func redownloadHistory(id: UUID) -> UUID? {
        guard let entry = history.first(where: { $0.id == id }) else { return nil }
        guard let newID = enqueue(url: entry.url,
                                  pageURL: entry.pageURL,
                                  pageTitle: entry.pageTitle,
                                  referer: entry.referer,
                                  cookie: nil,
                                  userAgent: entry.userAgent,
                                  audioOnly: entry.audioOnly) else { return nil }
        if let index = index(of: newID) {
            jobs[index].selectedHeight = entry.selectedHeight
            jobs[index].audioFormat = entry.audioFormat
            jobs[index].forceMP4 = entry.forceMP4
        }
        return newID
    }

    func removeHistory(id: UUID) {
        let before = history.count
        history.removeAll { $0.id == id }
        guard history.count != before else { return }
        scheduleHistorySave()
        onHistoryChange?()
    }

    func clearHistory() {
        guard !history.isEmpty else { return }
        history.removeAll()
        scheduleHistorySave()
        onHistoryChange?()
    }

    /// Applies the retention setting immediately (Preferences, launch, new entry).
    /// Always notifies, because the window also displays the current duration.
    func pruneHistory() {
        if trimHistory() {
            scheduleHistorySave()
        }
        onHistoryChange?()
    }

    /// The single terminal transition for a successful download. Keeping the
    /// history write here means every engine path records exactly once.
    private func completeJob(index: Int, filePath: String, open: Bool = true) {
        jobs[index].status = .finished
        jobs[index].progress = 1
        jobs[index].finishedAt = Date()
        jobs[index].speed = ""
        jobs[index].eta = ""
        jobs[index].filePath = filePath
        if open, settings.openWhenDone {
            NSWorkspace.shared.open(URL(fileURLWithPath: filePath))
        }
        recordHistory(jobs[index])
    }

    /// Records only successful downloads; a retry of the same job updates its entry.
    func recordHistory(_ job: MediaJob) {
        guard job.status == .finished, let file = job.filePath, !file.isEmpty else { return }
        var record = job
        record.cookie = nil
        record.error = nil
        record.progress = 1
        record.speed = ""
        record.eta = ""
        if record.finishedAt == nil { record.finishedAt = Date() }
        history.removeAll { $0.id == record.id }
        history.insert(record, at: 0)
        _ = trimHistory()
        scheduleHistorySave()
        onHistoryChange?()
    }

    /// Smoke-only helper: complete a queued job through the real terminal path,
    /// with a small local file so history persistence and row actions can be checked.
    func debugCompleteJob(url: String, pageURL: String) -> (id: UUID, path: String)? {
        guard let id = enqueue(url: url, pageURL: pageURL),
              let index = index(of: id) else { return nil }
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("takeit-history-download-\(id.uuidString).mp4").path
        try? Data(repeating: 0x41, count: 256).write(to: URL(fileURLWithPath: path))
        completeJob(index: index, filePath: path, open: false)
        return (id, path)
    }

    /// Smoke-only helper: seed a finished entry without running a download.
    @discardableResult
    func debugAddHistory(url: String, title: String, finishedAt: Date, pageURL: String? = nil) -> UUID {
        var job = MediaJob(url: url)
        job.pageURL = pageURL
        job.referer = pageURL
        job.title = title
        job.status = .finished
        job.progress = 1
        job.finishedAt = finishedAt
        job.filePath = FileManager.default.temporaryDirectory
            .appendingPathComponent("takeit-history-\(job.id.uuidString).mp4").path
        recordHistory(job)
        return job.id
    }

    /// Re-queue jobs interrupted by a previous quit (called once at launch).
    func resumeQueue() {
        pump()
    }

    func reveal(id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if let path = job.filePath {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            NSWorkspace.shared.open(settings.downloadURL)
        }
    }

    func openDownloadFolder() {
        try? FileManager.default.createDirectory(at: settings.downloadURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(settings.downloadURL)
    }

    var ytdlpPath: String? { ToolLocator.find("yt-dlp", override: settings.ytdlpPath) }
    var ffmpegPath: String? { ToolLocator.find("ffmpeg", override: settings.ffmpegPath) }
    var activeJobs: Int { jobs.filter { $0.status.isActive }.count }

    // MARK: - Queue

    private func pump() {
        guard !isSmokeSession else { return }
        let limit = max(1, settings.maxConcurrent)
        var guardCount = 0
        while activeCount < limit, let next = jobs.first(where: { $0.status == .queued }) {
            begin(id: next.id)
            guardCount += 1
            if guardCount > 50 { break }
        }
    }

    private var activeCount: Int {
        jobs.filter { $0.status == .probing || $0.status == .downloading || $0.status == .processing }.count
    }

    private func begin(id: UUID) {
        guard let index = index(of: id) else { return }
        jobs[index].status = .probing
        jobs[index].error = nil
        let current = jobs[index]
        work[id] = work[id] ?? Work()
        let generation = nextGeneration(id)

        guard let ytdlp = ytdlpPath else {
            fallback(id: id, reason: "yt-dlp introuvable. Installe-le avec « brew install yt-dlp » ou indique son chemin dans les réglages.")
            return
        }

        let process = LineProcess()
        work[id]?.process = process
        let capture = Capture()
        let cookieFile = Engine.cookieFile(for: current.url,
                                           header: current.cookie,
                                           directory: Self.sessionDirectory)
        if let cookie = current.cookie, !cookie.isEmpty, cookieFile == nil {
            jobs[index].status = .failed
            jobs[index].error = "Impossible d'écrire les cookies de session sur le disque ; téléchargement annulé par sécurité."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }
        if let cookieFile { work[id]?.cookieFiles.append(cookieFile) }

        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.generations[id] == generation,
                  let index = self.index(of: id),
                  self.jobs[index].status == .probing else { return }
            self.work[id]?.process?.terminate()
        }
        probeWatchdogs[id] = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 180, execute: watchdog)

        process.launch(executable: ytdlp,
                       arguments: Engine.probeArguments(url: current.url,
                                                       settings: settings,
                                                       referer: current.referer,
                                                       cookie: current.cookie,
                                                       cookieFile: cookieFile?.path),
                       onLine: { line, isError in
            if isError {
                capture.append(error: line)
            } else {
                capture.append(stdout: line)
            }
        },
                       onExit: { [weak self] status in
            Task { @MainActor in
                self?.finishProbe(id: id, generation: generation, status: status, capture: capture)
            }
        })
    }

    private func finishProbe(id: UUID, generation: Int, status: Int32, capture: Capture) {
        probeWatchdogs[id]?.cancel()
        probeWatchdogs[id] = nil
        guard generations[id] == generation else { return }
        guard let index = index(of: id) else { return }
        guard jobs[index].status != .cancelled, !(work[id]?.cancelled ?? false) else { return }
        work[id]?.process = nil

        let captured = capture.snapshot()
        if status == 0, let data = captured.stdout.data(using: .utf8),
           let info = Engine.parseProbe(data) {
            var job = jobs[index]
            job.title = info.title
            job.thumbnail = info.thumbnail
            job.duration = info.duration
            job.site = info.uploader
            job.heights = info.heights
            jobs[index] = job

            let heights = info.heights.filter { $0 > 0 }
            if settings.askForQuality && !job.audioOnly && heights.count > 1 {
                jobs[index].status = .needsQuality
                pump()
                return
            }
            startDownload(id: id)
        } else {
            fallback(id: id)
        }
    }

    // MARK: - Download

    private func startDownload(id: UUID) {
        guard let index = index(of: id) else { return }
        let job = jobs[index]
        work[id] = work[id] ?? Work()
        let generation = nextGeneration(id)
        jobs[index].status = .downloading
        jobs[index].progress = 0
        jobs[index].speed = ""
        jobs[index].eta = ""
        jobs[index].error = nil
        armDownloadTimeout(id: id, generation: generation)

        guard let ytdlp = ytdlpPath else {
            fallback(id: id)
            return
        }

        // A site that only exposes a stream hash must still produce a readable
        // file name: the page title (when the browser knows it) wins.
        var literalTitle: String?
        if let pageTitle = job.pageTitle, !pageTitle.isEmpty,
           let extracted = job.title, Engine.isOpaqueTitle(extracted) {
            literalTitle = Engine.sanitizedFileName(pageTitle, fallback: "media")
        }
        let template = Engine.outputTemplate(directory: settings.downloadURL,
                                             templateName: settings.fileNameTemplate,
                                             literalTitle: literalTitle)
        let selector = Engine.formatSelector(maxHeight: job.selectedHeight ?? settings.maxHeight,
                                             audioOnly: job.audioOnly)
        let cookieFile = Engine.cookieFile(for: job.url,
                                           header: job.cookie,
                                           directory: Self.sessionDirectory)
        if let cookie = job.cookie, !cookie.isEmpty, cookieFile == nil {
            jobs[index].status = .failed
            jobs[index].error = "Impossible d'écrire les cookies de session sur le disque ; téléchargement annulé par sécurité."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }
        let arguments = Engine.downloadArguments(url: job.url,
                                                 selector: selector,
                                                 settings: settings,
                                                 referer: job.referer,
                                                 cookie: job.cookie,
                                                 cookieFile: cookieFile?.path,
                                                 userAgent: job.userAgent,
                                                 audioOnly: job.audioOnly,
                                                 audioFormat: job.audioFormat,
                                                 forceMP4: job.forceMP4,
                                                 outputTemplate: template)
        try? FileManager.default.createDirectory(at: settings.downloadURL, withIntermediateDirectories: true)

        let process = LineProcess()
        work[id]?.process = process
        let capture = Capture()
        if let cookieFile { work[id]?.cookieFiles.append(cookieFile) }

        process.launch(executable: ytdlp, arguments: arguments, onLine: { [weak self] line, isError in
            if let progress = Engine.parseProgress(line) {
                Task { @MainActor in
                    self?.apply(progress: progress, to: id, generation: generation)
                }
            } else if let file = Engine.parseFileLine(line) {
                capture.set(path: file)
            } else if isError {
                capture.append(error: line)
            }
        }, onExit: { [weak self] status in
            Task { @MainActor in
                self?.finishDownload(id: id, generation: generation, status: status, capture: capture)
            }
        })
    }

    private func apply(progress: Engine.Progress, to id: UUID, generation: Int) {
        guard generations[id] == generation,
              let index = index(of: id),
              jobs[index].status == .downloading else { return }
        // yt-dlp reports every fragment: several hundred lines per second on a
        // long HLS. Redrawing the list at that rate is wasted work.
        let now = Date()
        guard now.timeIntervalSince(work[id]?.lastProgressAt ?? .distantPast) >= 0.2 else { return }
        work[id]?.lastProgressAt = now
        armDownloadTimeout(id: id, generation: generation)
        jobs[index].progress = progress.percent
        jobs[index].speed = progress.speed
        jobs[index].eta = progress.eta
        jobs[index].bytesDownloaded = progress.downloaded
        jobs[index].bytesTotal = progress.total
    }

    private func finishDownload(id: UUID, generation: Int, status: Int32, capture: Capture) {
        guard generations[id] == generation else { return }
        guard let index = index(of: id) else { return }
        let cancelled = (work[id]?.cancelled ?? false) || jobs[index].status == .cancelled
        work[id]?.process = nil
        if cancelled {
            jobs[index].status = .cancelled
            cleanup(id)
            pump()
            return
        }
        if work[id]?.timedOut == true {
            jobs[index].status = .failed
            jobs[index].error = "Délai dépassé : aucun progrès pendant 10 minutes."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }

        let captured = capture.snapshot()
        let errors = captured.errors
        if status == 0, let file = captured.path, !file.isEmpty {
            completeJob(index: index, filePath: file)
            cleanup(id)
            pump()
            return
        }
        if status == 0 {
            // Never guess the output file: a wrong guess would present a partial
            // or another job's file as this download's result.
            jobs[index].status = .failed
            jobs[index].error = "yt-dlp s'est terminé sans indiquer le fichier produit."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }

        if !(work[id]?.directTried ?? false) || !(work[id]?.manifestTried ?? false) {
            fallback(id: id, errorTail: errors)
            return
        }

        jobs[index].status = .failed
        jobs[index].error = Self.describe(errors: errors, status: status)
        jobs[index].finishedAt = Date()
        cleanup(id)
        pump()
    }

    // MARK: - Fallbacks

    private func fallback(id: UUID, reason: String? = nil, errorTail: [String] = []) {
        guard let index = index(of: id) else { return }
        guard jobs[index].status != .cancelled else { return }
        if let reason { jobs[index].error = reason }
        work[id]?.process = nil
        let job = jobs[index]

        switch EngineHint.kind(of: job.url) {
        case .manifest:
            if !(work[id]?.manifestTried ?? false) {
                work[id]?.manifestTried = true
                startFFmpeg(id: id)
                return
            }
        case .mediaFile:
            if !(work[id]?.directTried ?? false) {
                work[id]?.directTried = true
                startDirect(id: id)
                return
            }
        case .unknown:
            if !(work[id]?.directTried ?? false) {
                work[id]?.directTried = true
                startDirect(id: id)
                return
            }
        }

        jobs[index].status = .failed
        if jobs[index].error == nil || jobs[index].error?.isEmpty == true {
            jobs[index].error = Self.describe(errors: errorTail, status: -1)
        }
        jobs[index].finishedAt = Date()
        cleanup(id)
        pump()
    }

    private func startDirect(id: UUID) {
        guard let index = index(of: id) else { return }
        let job = jobs[index]
        guard let mediaURL = URL(string: job.url), mediaURL.host != nil else {
            jobs[index].status = .failed
            jobs[index].error = "Lien média invalide."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }
        if job.audioOnly, let ext = Engine.preferredExtension(for: job.url),
           ["mp4", "m4v", "webm", "mkv", "mov", "flv", "ts"].contains(ext) {
            jobs[index].status = .failed
            jobs[index].error = "Ce lien direct est une vidéo : la conversion audio nécessite yt-dlp."
            jobs[index].finishedAt = Date()
            cleanup(id)
            pump()
            return
        }
        jobs[index].status = .downloading
        jobs[index].progress = 0
        jobs[index].error = nil
        try? FileManager.default.createDirectory(at: settings.downloadURL, withIntermediateDirectories: true)

        var fileName = Engine.sanitizedFileName(job.displayTitle, fallback: "media")
        let existingExtension = (fileName as NSString).pathExtension.lowercased()
        if existingExtension.isEmpty || !Engine.mediaExtensions.contains(existingExtension),
           let pathExtension = Engine.preferredExtension(for: job.url) {
            fileName += ".\(pathExtension)"
        }
        let destination = Engine.uniqueDestination(in: settings.downloadURL, fileName: fileName)
        let generation = nextGeneration(id)

        var headers: [String: String] = [:]
        if let referer = job.referer, !referer.isEmpty { headers["Referer"] = referer }
        if let cookie = job.cookie, !cookie.isEmpty { headers["Cookie"] = cookie }
        if let ua = job.userAgent, !ua.isEmpty { headers["User-Agent"] = ua }
        for (name, value) in settings.extraHeaderLines { headers[name] = value }

        let download = DirectDownload(url: mediaURL,
                                      headers: headers,
                                      proxy: settings.proxyURL,
                                      insecureTLS: settings.insecureTLS,
                                      destination: destination,
                                      onProgress: { [weak self] percent, downloaded, total, speed in
            Task { @MainActor in
                guard let self, self.generations[id] == generation,
                      let index = self.index(of: id),
                      self.jobs[index].status == .downloading else { return }
                self.armDownloadTimeout(id: id, generation: generation)
                self.jobs[index].progress = percent
                self.jobs[index].bytesDownloaded = downloaded
                self.jobs[index].bytesTotal = total
                self.jobs[index].speed = speed
            }
        },
                                      onFinish: { [weak self] result in
            Task { @MainActor in
                guard let self, self.generations[id] == generation,
                      let index = self.index(of: id) else { return }
                self.work[id]?.direct = nil
                if self.jobs[index].status == .cancelled {
                    self.cleanup(id)
                    self.pump()
                    return
                }
                if self.work[id]?.timedOut == true {
                    self.jobs[index].status = .failed
                    self.jobs[index].error = "Délai dépassé : aucun progrès pendant 10 minutes."
                    self.jobs[index].finishedAt = Date()
                    self.cleanup(id)
                    self.pump()
                    return
                }
                switch result {
                case .success(let url):
                    self.completeJob(index: index, filePath: url.path)
                    self.cleanup(id)
                    self.pump()
                case .failure(let error):
                    if self.work[id]?.cancelled == true {
                        self.jobs[index].status = .cancelled
                        self.cleanup(id)
                        self.pump()
                    } else {
                        self.jobs[index].error = error.localizedDescription
                        self.finishDirectFailure(id: id)
                    }
                }
            }
        })
        work[id]?.direct = download
        download.start()
    }

    private func finishDirectFailure(id: UUID) {
        guard let index = index(of: id) else { return }
        if !(work[id]?.manifestTried ?? false), EngineHint.kind(of: jobs[index].url) == .manifest {
            work[id]?.manifestTried = true
            startFFmpeg(id: id)
            return
        }
        jobs[index].status = .failed
        if jobs[index].error == nil {
            jobs[index].error = "Téléchargement direct impossible. Essaie le mode interactif (⌘⇧B)."
        }
        jobs[index].finishedAt = Date()
        cleanup(id)
        pump()
    }

    private func startFFmpeg(id: UUID) {
        guard let index = index(of: id) else { return }
        guard let ffmpeg = ffmpegPath else {
            jobs[index].status = .failed
            jobs[index].error = "ffmpeg introuvable : impossible de traiter ce flux HLS/DASH."
            cleanup(id)
            pump()
            return
        }
        guard !Engine.isSOCKSProxy(settings.proxyURL) else {
            // Never silently bypass the user's proxy: ffmpeg only supports HTTP proxies.
            jobs[index].status = .failed
            jobs[index].error = "ffmpeg ne gère pas les proxys SOCKS. Utilise un proxy HTTP pour ce flux."
            cleanup(id)
            pump()
            return
        }
        let job = jobs[index]
        jobs[index].status = .downloading
        jobs[index].progress = 0
        jobs[index].error = nil
        try? FileManager.default.createDirectory(at: settings.downloadURL, withIntermediateDirectories: true)

        var name = Engine.sanitizedFileName(job.displayTitle, fallback: "flux")
        let outputExtension = job.audioOnly ? (job.audioFormat == "aac" ? "m4a" : job.audioFormat) : "mp4"
        if (name as NSString).pathExtension.lowercased() != outputExtension {
            name += ".\(outputExtension)"
        }
        let destination = Engine.uniqueDestination(in: settings.downloadURL, fileName: name)
        let generation = nextGeneration(id)
        armDownloadTimeout(id: id, generation: generation)

        var headers: [String: String] = [:]
        if let referer = job.referer, !referer.isEmpty { headers["Referer"] = referer }
        if let cookie = job.cookie, !cookie.isEmpty { headers["Cookie"] = cookie }
        if let ua = job.userAgent, !ua.isEmpty { headers["User-Agent"] = ua }
        for (name, value) in settings.extraHeaderLines { headers[name] = value }

        let arguments = Engine.ffmpegArguments(url: job.url,
                                               headers: headers,
                                               proxy: settings.proxyURL,
                                               insecureTLS: settings.insecureTLS,
                                               audioOnly: job.audioOnly,
                                               audioFormat: job.audioFormat,
                                               destination: destination.path)
        let process = LineProcess()
        work[id]?.process = process
        let capture = Capture()
        let duration = job.duration ?? 0

        process.launch(executable: ffmpeg, arguments: arguments, onLine: { [weak self] line, isError in
            if let seconds = Self.ffmpegTime(line) {
                let percent = duration > 0 ? min(1, seconds / duration) : 0
                Task { @MainActor in
                    guard let self, self.generations[id] == generation,
                          let index = self.index(of: id),
                          self.jobs[index].status == .downloading else { return }
                    self.armDownloadTimeout(id: id, generation: generation)
                    if percent > 0 { self.jobs[index].progress = percent }
                    self.jobs[index].eta = duration > 0 ? Self.formatEta(duration - seconds) : ""
                }
            } else if line.hasPrefix("speed=") {
                let value = String(line.dropFirst("speed=".count)).trimmingCharacters(in: .whitespaces)
                Task { @MainActor in
                    guard let self, self.generations[id] == generation,
                          let index = self.index(of: id) else { return }
                    self.jobs[index].speed = value == "N/A" ? "" : value
                }
            } else if isError {
                capture.append(error: line)
            }
        }, onExit: { [weak self] status in
            Task { @MainActor in
                guard let self, self.generations[id] == generation,
                      let index = self.index(of: id) else { return }
                self.work[id]?.process = nil
                if self.work[id]?.timedOut == true {
                    self.jobs[index].status = .failed
                    self.jobs[index].error = "Délai dépassé : aucun progrès pendant 10 minutes."
                } else if self.jobs[index].status == .cancelled || self.work[id]?.cancelled == true {
                    self.jobs[index].status = .cancelled
                } else if status == 0, FileManager.default.fileExists(atPath: destination.path) {
                    self.completeJob(index: index, filePath: destination.path)
                } else {
                    self.jobs[index].status = .failed
                    let errors = capture.snapshot().errors
                    self.jobs[index].error = Self.describe(errors: errors, status: status)
                }
                self.cleanup(id)
                self.pump()
            }
        })
    }

    // MARK: - Helpers

    /// Terminate a download that has made no progress for ten minutes.
    private func armDownloadTimeout(id: UUID, generation: Int) {
        work[id]?.watchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generations[id] == generation,
                  let index = self.index(of: id),
                  self.jobs[index].status == .downloading else { return }
            self.work[id]?.timedOut = true
            self.work[id]?.process?.terminate()
            self.work[id]?.direct?.cancel()
        }
        work[id]?.watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 600, execute: item)
    }

    private func notify() {
        onChange?()
    }

    private func index(of id: UUID) -> Int? {
        jobs.firstIndex { $0.id == id }
    }

    private func cleanup(_ id: UUID) {
        probeWatchdogs[id]?.cancel()
        probeWatchdogs[id] = nil
        work[id]?.watchdog?.cancel()
        if let files = work[id]?.cookieFiles {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        work[id] = nil
    }

    /// Called when the app terminates: persist now and stop child processes.
    func shutdown() {
        saveWorkItem?.cancel()
        historySaveItem?.cancel()
        persist()
        persistHistory()
        for item in work.values {
            item.watchdog?.cancel()
            item.cancelled = true
            item.process?.terminate()
            item.direct?.cancel()
            for file in item.cookieFiles { try? FileManager.default.removeItem(at: file) }
        }
        work.removeAll()
    }

    /// Temporary cookie files live outside the queue and never outlive their job.
    private static var sessionDirectory: URL {
        AppSettings.supportDirectory.appendingPathComponent("Sessions", isDirectory: true)
    }

    @discardableResult
    private func nextGeneration(_ id: UUID) -> Int {
        let next = (generations[id] ?? 0) + 1
        generations[id] = next
        return next
    }

    private static func normalize(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        let candidate = raw.contains("://") ? raw : "https://\(raw)"
        guard let url = URL(string: candidate), let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func describe(errors: [String], status: Int32) -> String {
        let useful = errors
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("[download]") }
            .suffix(3)
            .joined(separator: " ")
        if !useful.isEmpty { return useful }
        return "Le téléchargement a échoué (code \(status)). Essaie le mode interactif (⌘⇧B)."
    }

    private static func ffmpegTime(_ line: String) -> Double? {
        for key in ["out_time_us=", "out_time_ms="] where line.hasPrefix(key) {
            if let value = Double(line.dropFirst(key.count)) { return value / 1_000_000 }
        }
        return nil
    }

    private static func formatEta(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < 86400 else { return "" }
        let total = Int(seconds)
        let minutes = total / 60
        let remaining = total % 60
        return String(format: "%d:%02d", minutes, remaining)
    }

    // MARK: - Persistence

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.persist() }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: item)
    }

    private func persist() {
        // A smoke run must leave the user's saved queue exactly as it found it.
        guard !isSmokeSession else { return }
        let snapshot = Array(jobs.prefix(200))
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: AppSettings.queueFile, options: .atomic)
        }
    }

    private func loadQueue() {
        guard let data = try? Data(contentsOf: AppSettings.queueFile),
              let decoded = try? JSONDecoder().decode([MediaJob].self, from: data) else {
            return
        }
        jobs = decoded.filter { job in
            guard !job.url.isEmpty, let url = URL(string: job.url), url.host != nil else { return false }
            return true
        }.map { job in
            var copy = job
            if !copy.status.isFinished {
                copy.status = .queued
                copy.progress = 0
                copy.speed = ""
                copy.eta = ""
            }
            return copy
        }
    }

    private func scheduleHistorySave() {
        historySaveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.persistHistory() }
        historySaveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: item)
    }

    private func persistHistory() {
        guard !isSmokeSession else { return }
        writeHistory()
    }

    private func writeHistory() {
        if let data = try? JSONEncoder().encode(history) {
            try? data.write(to: AppSettings.historyFile, options: .atomic)
        }
    }

    /// Smoke-only: write and re-read history.json in the isolated support folder.
    func debugPersistHistory() {
        guard isSmokeSession else { return }
        writeHistory()
    }

    func debugReloadHistory() {
        guard isSmokeSession else { return }
        loadHistory()
        onHistoryChange?()
    }

    private func loadHistory() {
        // First launch after the history feature: import finished queue entries.
        // The new file then exists, so clearing history will not re-import them.
        let historyExists = FileManager.default.fileExists(atPath: AppSettings.historyFile.path)
        guard let data = try? Data(contentsOf: AppSettings.historyFile),
              let decoded = try? JSONDecoder().decode([MediaJob].self, from: data) else {
            if !historyExists {
                let finished = jobs.filter { $0.status == .finished && $0.filePath != nil }
                if !finished.isEmpty {
                    history = finished.sorted {
                        ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt)
                    }
                    _ = trimHistory()
                    // Persist even when everything expired: the file marks the
                    // migration as done and avoids re-importing old queue jobs.
                    persistHistory()
                }
            }
            return
        }
        history = decoded.filter { job in
            guard !job.url.isEmpty, let url = URL(string: job.url), url.host != nil else { return false }
            return true
        }.sorted {
            ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt)
        }
        if trimHistory() {
            persistHistory()
        }
    }

    @discardableResult
    private func trimHistory(now: Date = Date()) -> Bool {
        guard let cutoff = HistoryPolicy.cutoff(for: settings.historyRetentionDays, now: now) else {
            return false
        }
        let before = history.count
        history.removeAll { ($0.finishedAt ?? $0.createdAt) < cutoff }
        return history.count != before
    }
}
