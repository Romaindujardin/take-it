import Foundation
import CFNetwork

// MARK: - Probe result

struct ProbeInfo {
    var title: String?
    var thumbnail: String?
    var duration: Double?
    var uploader: String?
    var webpageURL: String?
    var heights: [Int] = []
    var isPlaylist = false
}

// MARK: - Command building / parsing

enum Engine {
    static func probeArguments(url: String,
                               settings: AppSettings,
                               referer: String? = nil,
                               cookie: String? = nil,
                               cookieFile: String? = nil) -> [String] {
        var args = ["-J", "--no-warnings", "--no-playlist", "--no-colors", "--socket-timeout", "30"]
        args.append(contentsOf: networkArguments(settings: settings))
        if let referer, !referer.isEmpty {
            args.append(contentsOf: ["--add-header", "Referer:\(cleanHeader(referer))"])
        }
        if let cookieFile, !cookieFile.isEmpty {
            args.append(contentsOf: ["--cookies", cookieFile])
        }
        // Deliberately no Cookie header fallback: it would expose the session in `ps`.
        // Store refuses to start when the file cannot be written.
        args.append(url)
        return args
    }

    /// Session cookies are written to a private file: passing them as `--add-header Cookie:…`
    /// would expose them in `ps` output for every local process.
    static func cookieFile(for urlString: String, header: String?, directory: URL) -> URL? {
        guard let header, !header.isEmpty,
              let host = URL(string: urlString)?.host?.lowercased(), !host.isEmpty else { return nil }
        let expiry = Int(Date().addingTimeInterval(60 * 60 * 12).timeIntervalSince1970)
        var lines = [
            "# Netscape HTTP Cookie File",
            "# Written by Take It for the current guided-browser session.",
            ""
        ]
        var seen = Set<String>()
        for pair in header.split(separator: ";") {
            let item = pair.trimmingCharacters(in: .whitespaces)
            guard let equals = item.firstIndex(of: "=") else { continue }
            let name = String(item[..<equals]).trimmingCharacters(in: .whitespaces)
            let value = String(item[item.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !value.contains(where: { $0 == "\t" || $0 == "\n" || $0 == "\r" }),
                  seen.insert(name).inserted else { continue }
            lines.append("\(host)\tFALSE\t/\tFALSE\t\(expiry)\t\(name)\t\(value)")
        }
        guard lines.count > 3 else { return nil }
        let file = directory.appendingPathComponent("cookies-\(UUID().uuidString).txt")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return file
        } catch {
            return nil
        }
    }

    static func cleanHeader(_ value: String) -> String {
        value.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "").trimmingCharacters(in: .whitespaces)
    }

    static func networkArguments(settings: AppSettings) -> [String] {
        var args: [String] = []
        if !settings.proxyURL.trimmingCharacters(in: .whitespaces).isEmpty {
            args.append(contentsOf: ["--proxy", settings.proxyURL.trimmingCharacters(in: .whitespaces)])
        }
        if !settings.cookiesFromBrowser.isEmpty {
            args.append(contentsOf: ["--cookies-from-browser", settings.cookiesFromBrowser])
        }
        if !settings.userAgent.isEmpty {
            args.append(contentsOf: ["--user-agent", settings.userAgent])
        }
        if settings.insecureTLS {
            args.append("--no-check-certificates")
        }
        return args
    }

    /// Credentials embedded in a proxy URL, if any (`http://user:pass@host:port`).
    static func proxyCredentials(from string: String) -> (user: String, password: String)? {
        let raw = string.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        let withScheme = raw.contains("://") ? raw : "http://\(raw)"
        guard let components = URLComponents(string: withScheme),
              let user = components.user, !user.isEmpty,
              let password = components.password else { return nil }
        return (user, password)
    }

    static func proxyAuthorization(from string: String) -> String? {
        let raw = string.trimmingCharacters(in: .whitespaces)
        let withScheme = raw.contains("://") ? raw : "http://\(raw)"
        if URLComponents(string: withScheme)?.scheme?.lowercased().hasPrefix("socks") == true {
            return nil // SOCKS authentication is negotiated by the transport, not an HTTP header.
        }
        guard let credentials = proxyCredentials(from: string),
              let data = "\(credentials.user):\(credentials.password)".data(using: .utf8) else { return nil }
        return "Basic \(data.base64EncodedString())"
    }

    static func parseProbe(_ data: Data) -> ProbeInfo? {
        guard !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var info = ProbeInfo()
        info.title = object["title"] as? String
        info.thumbnail = object["thumbnail"] as? String
        info.duration = (object["duration"] as? NSNumber)?.doubleValue
        info.uploader = object["uploader"] as? String
        info.webpageURL = object["webpage_url"] as? String
        info.isPlaylist = object["_type"] as? String == "playlist"

        var heights = Set<Int>()
        if let formats = object["formats"] as? [[String: Any]] {
            for format in formats {
                guard let height = (format["height"] as? NSNumber)?.intValue, height >= 144 else { continue }
                let vcodec = format["vcodec"] as? String ?? "none"
                if vcodec != "none" { heights.insert(height) }
            }
        }
        if let height = (object["height"] as? NSNumber)?.intValue, height > 0 {
            heights.insert(height)
        }
        info.heights = heights.sorted(by: >)
        return info
    }

    /// A title the extractor only got from the stream's own file name (a hash,
    /// a slug) rather than the page's real title.
    static func isOpaqueTitle(_ raw: String) -> Bool {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count >= 20, !title.contains(" ") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        return title.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// When the page gives a real title, it names the file: an opaque extractor
    /// title would otherwise produce `uniIl5zb0ow… [uniIl5zb0ow…].mp4`.
    /// The literal part is escaped so yt-dlp does not read it as a template.
    static func outputTemplate(directory: URL, templateName: String, literalTitle: String?) -> String {
        let trimmed = templateName.trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "%(title).150B [%(id)s].%(ext)s" : trimmed
        guard let literalTitle, !literalTitle.isEmpty else {
            return "\(directory.path)/\(name)"
        }
        let safe = literalTitle.replacingOccurrences(of: "%", with: "")
        return "\(directory.path)/\(safe) [%(id)s].%(ext)s"
    }

    static func formatSelector(maxHeight: Int, audioOnly: Bool) -> String {
        if audioOnly { return "bestaudio/best" }
        if maxHeight > 0 {
            return "bv*[height<=\(maxHeight)]+ba/b[height<=\(maxHeight)]/b"
        }
        return "bv*+ba/b"
    }

    static func downloadArguments(url: String,
                                  selector: String,
                                  settings: AppSettings,
                                  referer: String?,
                                  cookie: String?,
                                  cookieFile: String? = nil,
                                  userAgent: String?,
                                  audioOnly: Bool,
                                  audioFormat: String,
                                  forceMP4: Bool,
                                  outputTemplate: String) -> [String] {
        var args: [String] = [
            "--newline",
            // Without --progress, yt-dlp prints no progress at all when stdout is
            // not a terminal: the download ran while the UI stayed at 0 %.
            "--progress",
            "--no-colors",
            "--no-warnings",
            "--no-playlist",
            "--retries", "5",
            "--fragment-retries", "5",
            "--socket-timeout", "30",
            "--concurrent-fragments", "4",
            "-f", selector,
            "-o", outputTemplate,
            "--progress-template",
            "download:SIPHONPROG|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(progress.downloaded_bytes)s|%(progress.total_bytes_estimate)s",
            "--print", "after_move:SIPHONFILE|%(filepath)s"
        ]
        if forceMP4 && !audioOnly {
            args.append(contentsOf: ["--merge-output-format", "mp4", "--remux-video", "mp4"])
        }
        if audioOnly {
            args.append(contentsOf: ["-x", "--audio-format", audioFormat, "--audio-quality", "0"])
        }
        args.append(contentsOf: networkArguments(settings: settings))
        if let userAgent, !userAgent.isEmpty {
            args.append(contentsOf: ["--add-header", "User-Agent:\(userAgent)"])
        }
        if let referer, !referer.isEmpty {
            args.append(contentsOf: ["--add-header", "Referer:\(cleanHeader(referer))"])
        }
        if let cookieFile, !cookieFile.isEmpty {
            args.append(contentsOf: ["--cookies", cookieFile])
        }
        // Cookies leave only through the private cookie file.
        for (name, value) in settings.extraHeaderLines {
            args.append(contentsOf: ["--add-header", "\(name):\(cleanHeader(value))"])
        }
        args.append(url)
        return args
    }

    struct Progress {
        var percent: Double
        var speed: String
        var eta: String
        var downloaded: Int64
        var total: Int64
    }

    static func parseProgress(_ line: String) -> Progress? {
        let cleaned = line.hasPrefix("[download] ") ? String(line.dropFirst(11)) : line
        guard cleaned.hasPrefix("SIPHONPROG|") else { return nil }
        let parts = cleaned.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 6 else { return nil }
        let percent = Double(parts[1].replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces)) ?? 0
        // HLS progress estimates are floats ("548869008.0"): Int64 would drop them.
        let downloaded = Int64(Double(parts[4].trimmingCharacters(in: .whitespaces)) ?? 0)
        let total = Int64(Double(parts[5].trimmingCharacters(in: .whitespaces)) ?? 0)
        return Progress(percent: max(0, min(100, percent)) / 100,
                        speed: clean(parts[2]),
                        eta: clean(parts[3]),
                        downloaded: downloaded,
                        total: total)
    }

    static func parseFileLine(_ line: String) -> String? {
        guard line.hasPrefix("SIPHONFILE|") else { return nil }
        return String(line.dropFirst("SIPHONFILE|".count))
    }

    static func clean(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed == "NA" || trimmed == "N/A" ? "" : trimmed
    }

    // MARK: Direct / manifest

    static func proxyDictionary(from string: String) -> [AnyHashable: Any]? {
        let raw = string.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        let withScheme = raw.contains("://") ? raw : "http://\(raw)"
        guard let components = URLComponents(string: withScheme), let host = components.host else { return nil }
        let port = components.port ?? ((components.scheme?.hasPrefix("socks") == true) ? 1080 : 8080)
        if components.scheme?.hasPrefix("socks") == true {
            return [
                kCFNetworkProxiesSOCKSEnable: true,
                kCFNetworkProxiesSOCKSProxy: host,
                kCFNetworkProxiesSOCKSPort: port
            ]
        }
        return [
            kCFNetworkProxiesHTTPEnable: true,
            kCFNetworkProxiesHTTPProxy: host,
            kCFNetworkProxiesHTTPPort: port,
            kCFNetworkProxiesHTTPSEnable: true,
            kCFNetworkProxiesHTTPSProxy: host,
            kCFNetworkProxiesHTTPSPort: port
        ]
    }

    static func isSOCKSProxy(_ string: String) -> Bool {
        let raw = string.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return false }
        let withScheme = raw.contains("://") ? raw : "http://\(raw)"
        return URLComponents(string: withScheme)?.scheme?.lowercased().hasPrefix("socks") == true
    }

    static func ffmpegArguments(url: String,
                                headers: [String: String],
                                proxy: String,
                                insecureTLS: Bool,
                                audioOnly: Bool,
                                audioFormat: String,
                                destination: String) -> [String] {
        var headerBlock = ""
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            headerBlock += "\(name): \(value)\r\n"
        }
        var args = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y", "-progress", "pipe:1", "-nostats"]
        if !headerBlock.isEmpty {
            args.append(contentsOf: ["-headers", headerBlock])
        }
        if !proxy.isEmpty {
            args.append(contentsOf: ["-http_proxy", proxy])
        }
        if insecureTLS && url.lowercased().hasPrefix("https://") {
            args.append(contentsOf: ["-tls_verify", "0"])
        }
        // No `-bsf:a aac_adtstoasc`: it rejects non-AAC audio streams. The MP4
        // muxer inserts it automatically when the codec actually is AAC.
        args.append(contentsOf: ["-i", url])
        if audioOnly {
            args.append("-vn")
            switch audioFormat {
            case "mp3": args.append(contentsOf: ["-c:a", "libmp3lame", "-q:a", "0"])
            case "opus": args.append(contentsOf: ["-c:a", "libopus", "-b:a", "160k"])
            case "flac": args.append(contentsOf: ["-c:a", "flac"])
            case "wav": args.append(contentsOf: ["-c:a", "pcm_s16le"])
            default: args.append(contentsOf: ["-c:a", "aac", "-b:a", "192k"])
            }
        } else {
            args.append(contentsOf: ["-c", "copy", "-movflags", "+faststart"])
        }
        args.append(destination)
        return args
    }

    static let mediaExtensions: Set<String> = ["mp4", "m4v", "webm", "mkv", "mov", "flv", "ts",
                                               "mp3", "m4a", "aac", "ogg", "opus", "wav", "flac"]

    /// Best guess at the file extension when the URL path has none (e.g. `videoplayback?mime=video%2Fmp4`).
    static func preferredExtension(for urlString: String) -> String? {
        if let pathExtension = URL(string: urlString)?.pathExtension.lowercased(),
           !pathExtension.isEmpty, mediaExtensions.contains(pathExtension) {
            return pathExtension
        }
        let lower = urlString.lowercased()
        let hints: [(String, String)] = [
            ("mime=video%2fmp4", "mp4"), ("mime=video/mp4", "mp4"),
            ("mime=audio%2fmp4", "m4a"), ("mime=audio/mp4", "m4a"),
            ("mime=video%2fwebm", "webm"), ("mime=video/webm", "webm"),
            ("mime=audio%2fwebm", "webm"), ("mime=audio/webm", "webm"),
            ("mime=audio%2fmpeg", "mp3"), ("mime=audio/mpeg", "mp3"),
            ("mime=video%2fmp2t", "ts"), ("mime=video/mp2t", "ts")
        ]
        for (needle, ext) in hints where lower.contains(needle) { return ext }
        return nil
    }

    static func sanitizedFileName(_ raw: String, fallback: String) -> String {
        let base = raw.isEmpty ? fallback : raw
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = base.components(separatedBy: illegal).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "media" : String(trimmed.prefix(150))
    }

    static func uniqueDestination(in directory: URL, fileName: String) -> URL {
        let fileManager = FileManager.default
        var candidate = directory.appendingPathComponent(fileName)
        guard fileManager.fileExists(atPath: candidate.path) else { return candidate }
        let ext = candidate.pathExtension
        let stem = candidate.deletingPathExtension().lastPathComponent
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
            candidate = directory.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }
}

// MARK: - Direct HTTP download

final class DirectDownload: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var lastBytes: Int64 = 0
    private var lastTimestamp = Date()
    private let destination: URL
    private let insecureTLS: Bool
    private let originalHost: String
    private let callerHeaders: [String: String]
    private let proxyAuthorization: String?
    private let onProgress: (Double, Int64, Int64, String) -> Void
    private let onFinish: (Result<URL, Error>) -> Void
    private var finished = false

    init(url: URL,
         headers: [String: String],
         proxy: String,
         insecureTLS: Bool,
         destination: URL,
         onProgress: @escaping (Double, Int64, Int64, String) -> Void,
         onFinish: @escaping (Result<URL, Error>) -> Void) {
        self.destination = destination
        self.insecureTLS = insecureTLS
        self.originalHost = url.host?.lowercased() ?? ""
        self.callerHeaders = headers
        self.proxyAuthorization = Engine.proxyAuthorization(from: proxy)
        self.onProgress = onProgress
        self.onFinish = onFinish
        super.init()

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 60 * 60 * 8
        // Never use httpAdditionalHeaders for Cookie/Authorization: those headers
        // would follow every redirect, including to another host.
        if let proxyDictionary = Engine.proxyDictionary(from: proxy) {
            configuration.connectionProxyDictionary = proxyDictionary
        }
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let proxyAuthorization {
            request.setValue(proxyAuthorization, forHTTPHeaderField: "Proxy-Authorization")
        }
        task = session?.downloadTask(with: request)
    }

    func start() {
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        session?.finishTasksAndInvalidate()
    }

    /// URLSession keeps its delegate alive until invalidation: close it on every exit path.
    private func closeSession() {
        session?.finishTasksAndInvalidate()
        session = nil
    }

    /// A cookie for example.com also reaches www.example.com, but never a sibling host.
    static func sameCookieDomain(_ originalHost: String, _ newHost: String) -> Bool {
        let original = originalHost.lowercased()
        let target = newHost.lowercased()
        if original == target { return true }
        guard !original.isEmpty, !target.isEmpty else { return false }
        let looksNumeric: (String) -> Bool = { host in
            host.contains(":") || host.allSatisfy { $0.isNumber || $0 == "." }
        }
        guard !looksNumeric(original), !looksNumeric(target) else { return false }
        return target.hasSuffix("." + original)
    }

    /// Headers safe to forward to a redirect target: credentials and cookies stay on
    /// the original host, while proxy credentials follow the proxied request.
    static func redirectedHeaders(from headers: [String: String],
                                  originalHost: String,
                                  newHost: String,
                                  proxyAuthorization: String?) -> [String: String] {
        var result: [String: String] = [:]
        let sameHost = sameCookieDomain(originalHost, newHost)
        for (name, value) in headers {
            switch name.lowercased() {
            case "cookie", "authorization":
                if sameHost { result[name] = value }
            default:
                result[name] = value
            }
        }
        if let proxyAuthorization { result["Proxy-Authorization"] = proxyAuthorization }
        return result
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let newHost = request.url?.host?.lowercased() else {
            completionHandler(nil)
            return
        }
        var redirected = request
        // Drop anything URLSession may have copied from the credentialed request.
        for name in ["Cookie", "Authorization", "Proxy-Authorization"] {
            redirected.setValue(nil, forHTTPHeaderField: name)
        }
        let headers = Self.redirectedHeaders(from: callerHeaders,
                                             originalHost: originalHost,
                                             newHost: newHost,
                                             proxyAuthorization: proxyAuthorization)
        for (name, value) in headers {
            redirected.setValue(value, forHTTPHeaderField: name)
        }
        completionHandler(redirected)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if insecureTLS,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTimestamp)
        var speed = ""
        if elapsed > 0.25 {
            let delta = Double(totalBytesWritten - lastBytes)
            speed = Self.formatSpeed(delta / elapsed)
            lastBytes = totalBytesWritten
            lastTimestamp = now
        }
        let total = max(totalBytesExpectedToWrite, 0)
        let percent = total > 0 ? Double(totalBytesWritten) / Double(total) : 0
        onProgress(percent, totalBytesWritten, total, speed)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard !finished else { return }
        finished = true
        if let response = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(response.statusCode) {
            onFinish(.failure(NSError(domain: "Take It", code: response.statusCode,
                                      userInfo: [NSLocalizedDescriptionKey: "HTTP \(response.statusCode)"])))
            return
        }
        if let response = downloadTask.response as? HTTPURLResponse {
            let mime = response.mimeType?.lowercased() ?? ""
            if mime == "text/html" || mime == "application/xhtml+xml" || mime == "application/json" {
                try? FileManager.default.removeItem(at: location)
                onFinish(.failure(NSError(domain: "Take It", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Ce lien renvoie une page web, pas un média. Utilise « Ouvrir dans l'extraction guidée »."
                ])))
                return
            }
        }
        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            var target = destination
            if FileManager.default.fileExists(atPath: target.path) {
                target = Engine.uniqueDestination(in: destination.deletingLastPathComponent(),
                                                  fileName: destination.lastPathComponent)
            }
            try FileManager.default.moveItem(at: location, to: target)
            onFinish(.success(target))
        } catch {
            onFinish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // Invalidate even when didFinishDownloadingTo already flipped `finished`:
        // otherwise URLSession keeps this delegate alive for the process lifetime.
        closeSession()
        guard !finished else { return }
        finished = true
        if let error, (error as NSError).code != NSURLErrorCancelled {
            onFinish(.failure(error))
        } else if let error {
            onFinish(.failure(error))
        }
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "" }
        let units = ["o/s", "Ko/s", "Mo/s", "Go/s"]
        var value = bytesPerSecond
        var index = 0
        while value >= 1000 && index < units.count - 1 {
            value /= 1000
            index += 1
        }
        return String(format: "%.1f %@", value, units[index])
    }
}
