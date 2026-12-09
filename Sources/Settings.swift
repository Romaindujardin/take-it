import Foundation

struct AppSettings: Codable, Equatable {
    static let defaultUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.4 Safari/605.1.15"

    var downloadDirectory: String = AppSettings.defaultDownloadDirectory
    var maxHeight: Int = 0            // 0 = best available
    var askForQuality: Bool = true
    var audioOnly: Bool = false
    var audioFormat: String = "mp3"
    var forceMP4: Bool = true

    // Network / restrictive networks
    var proxyURL: String = ""         // http://host:port or socks5://host:port
    var userAgent: String = AppSettings.defaultUA
    var extraHeaders: String = ""     // one "Name: value" per line
    var cookiesFromBrowser: String = "" // "", safari, chrome, firefox, edge, brave
    var insecureTLS: Bool = false

    // Tools
    var ytdlpPath: String = ""
    var ffmpegPath: String = ""

    // Behaviour
    var maxConcurrent: Int = 2
    var fileNameTemplate: String = "%(title).150B [%(id)s].%(ext)s"
    var openWhenDone: Bool = false
    /// Guided browser: allow scripted pop-ups in a Take It window, or refuse them.
    var blockPopups: Bool = false
    /// Finished downloads kept in history; 0 means indefinitely.
    var historyRetentionDays: Int = 0

    static var defaultDownloadDirectory: String {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() as NSString).appendingPathComponent("Downloads")
    }

    var downloadURL: URL {
        let raw = downloadDirectory.trimmingCharacters(in: .whitespaces)
        let path = ((raw.isEmpty ? Self.defaultDownloadDirectory : raw) as NSString).expandingTildeInPath
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    var extraHeaderLines: [(String, String)] {
        extraHeaders
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> (String, String)? in
                guard let colon = line.firstIndex(of: ":") else { return nil }
                let name = line[..<colon].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !value.isEmpty else { return nil }
                return (name, value)
            }
    }

    // MARK: Persistence

    /// Smoke runs point this at a temporary folder so they never read or clear
    /// the user's real settings, queue or session cookies.
    static var supportOverride: URL?

    static var supportDirectory: URL {
        if let supportOverride {
            try? FileManager.default.createDirectory(at: supportOverride, withIntermediateDirectories: true)
            return supportOverride
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("Take It", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var settingsFile: URL { supportDirectory.appendingPathComponent("settings.json") }
    static var queueFile: URL { supportDirectory.appendingPathComponent("queue.json") }
    static var historyFile: URL { supportDirectory.appendingPathComponent("history.json") }
    static var bookmarksFile: URL { supportDirectory.appendingPathComponent("bookmarks.json") }

    static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsFile),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(self) {
            try? data.write(to: AppSettings.settingsFile, options: .atomic)
        }
    }
}

extension AppSettings {
    /// Tolerant decoding: adding a setting must not reset the user's whole configuration.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        downloadDirectory = try container.decodeIfPresent(String.self, forKey: .downloadDirectory)
            ?? defaults.downloadDirectory
        maxHeight = try container.decodeIfPresent(Int.self, forKey: .maxHeight) ?? defaults.maxHeight
        askForQuality = try container.decodeIfPresent(Bool.self, forKey: .askForQuality) ?? defaults.askForQuality
        audioOnly = try container.decodeIfPresent(Bool.self, forKey: .audioOnly) ?? defaults.audioOnly
        audioFormat = try container.decodeIfPresent(String.self, forKey: .audioFormat) ?? defaults.audioFormat
        forceMP4 = try container.decodeIfPresent(Bool.self, forKey: .forceMP4) ?? defaults.forceMP4
        proxyURL = try container.decodeIfPresent(String.self, forKey: .proxyURL) ?? defaults.proxyURL
        userAgent = try container.decodeIfPresent(String.self, forKey: .userAgent) ?? defaults.userAgent
        extraHeaders = try container.decodeIfPresent(String.self, forKey: .extraHeaders) ?? defaults.extraHeaders
        cookiesFromBrowser = try container.decodeIfPresent(String.self, forKey: .cookiesFromBrowser)
            ?? defaults.cookiesFromBrowser
        insecureTLS = try container.decodeIfPresent(Bool.self, forKey: .insecureTLS) ?? defaults.insecureTLS
        ytdlpPath = try container.decodeIfPresent(String.self, forKey: .ytdlpPath) ?? defaults.ytdlpPath
        ffmpegPath = try container.decodeIfPresent(String.self, forKey: .ffmpegPath) ?? defaults.ffmpegPath
        maxConcurrent = try container.decodeIfPresent(Int.self, forKey: .maxConcurrent) ?? defaults.maxConcurrent
        fileNameTemplate = try container.decodeIfPresent(String.self, forKey: .fileNameTemplate)
            ?? defaults.fileNameTemplate
        openWhenDone = try container.decodeIfPresent(Bool.self, forKey: .openWhenDone) ?? defaults.openWhenDone
        blockPopups = try container.decodeIfPresent(Bool.self, forKey: .blockPopups) ?? defaults.blockPopups
        historyRetentionDays = try container.decodeIfPresent(Int.self, forKey: .historyRetentionDays)
            ?? defaults.historyRetentionDays
        if !HistoryPolicy.options.contains(historyRetentionDays) {
            historyRetentionDays = 0
        }
    }
}

/// The retention choices exposed in Preferences and used when pruning history.
enum HistoryPolicy {
    /// 0 is "keep indefinitely"; the order is the menu order.
    static let options: [Int] = [1, 5, 15, 30, 0]

    static func label(for days: Int) -> String {
        switch days {
        case 0: return "Indéfiniment"
        case 1: return "1 jour"
        default: return "\(days) jours"
        }
    }

    static func detail(for days: Int) -> String {
        switch days {
        case 0: return "Historique conservé indéfiniment"
        case 1: return "Historique conservé 1 jour"
        default: return "Historique conservé \(days) jours"
        }
    }

    /// Returns nil when history must never expire.
    static func cutoff(for days: Int, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard days > 0 else { return nil }
        return calendar.date(byAdding: .day, value: -days, to: now)
    }
}

enum QualityPresets {
    static let heights: [Int] = [2160, 1440, 1080, 720, 480, 360]

    static func label(for height: Int) -> String {
        height == 0 ? "Meilleure disponible" : "\(height)p max"
    }
}
