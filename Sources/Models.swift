import Foundation

// MARK: - Job status

enum JobStatus: String, Codable {
    case queued
    case probing
    case needsQuality
    case downloading
    case processing
    case finished
    case failed
    case cancelled

    var label: String {
        switch self {
        case .queued: return "En attente"
        case .probing: return "Analyse du lien…"
        case .needsQuality: return "Qualité à choisir"
        case .downloading: return "Téléchargement"
        case .processing: return "Post-traitement"
        case .finished: return "Terminé"
        case .failed: return "Échec"
        case .cancelled: return "Annulé"
        }
    }

    var isActive: Bool {
        switch self {
        case .probing, .downloading, .processing: return true
        default: return false
        }
    }

    var isFinished: Bool {
        self == .finished || self == .failed || self == .cancelled
    }
}

// MARK: - Download job

struct MediaJob: Identifiable, Codable, Equatable {
    var id = UUID()
    var url: String
    var pageURL: String?
    var referer: String?
    var userAgent: String?
    /// Title of the page the media came from: used when the extractor only
    /// found a stream hash as a title.
    var pageTitle: String?
    var cookie: String?

    var title: String?
    var site: String?
    var thumbnail: String?
    var duration: Double?

    /// Video heights advertised by the extractor, highest first.
    var heights: [Int] = []
    /// nil means "best available".
    var selectedHeight: Int?
    var audioOnly: Bool = false
    var audioFormat: String = "mp3"
    var forceMP4: Bool = true


    var status: JobStatus = .queued
    var progress: Double = 0
    var speed: String = ""
    var eta: String = ""
    var bytesDownloaded: Int64 = 0
    var bytesTotal: Int64 = 0
    var filePath: String?
    var error: String?
    var createdAt = Date()
    var finishedAt: Date?

    /// Cookies are deliberately not persisted: they are session material.
    enum CodingKeys: String, CodingKey {
        case id, url, pageURL, referer, userAgent, pageTitle
        case title, site, thumbnail, duration
        case heights, selectedHeight, audioOnly, audioFormat, forceMP4
        case status, progress, speed, eta, bytesDownloaded, bytesTotal
        case filePath, error, createdAt, finishedAt
    }

    var displayTitle: String {
        if let title, !title.isEmpty {
            if let pageTitle, !pageTitle.isEmpty, Engine.isOpaqueTitle(title) {
                return pageTitle
            }
            return title
        }
        if let last = URL(string: url)?.lastPathComponent, !last.isEmpty { return last }
        return url
    }

    var host: String {
        URL(string: pageURL ?? url)?.host ?? ""
    }

}

extension MediaJob {
    /// Tolerant decoding: a queue written by an older build must survive new fields.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        pageURL = try container.decodeIfPresent(String.self, forKey: .pageURL)
        referer = try container.decodeIfPresent(String.self, forKey: .referer)
        userAgent = try container.decodeIfPresent(String.self, forKey: .userAgent)
        pageTitle = try container.decodeIfPresent(String.self, forKey: .pageTitle)
        cookie = nil
        title = try container.decodeIfPresent(String.self, forKey: .title)
        site = try container.decodeIfPresent(String.self, forKey: .site)
        thumbnail = try container.decodeIfPresent(String.self, forKey: .thumbnail)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        heights = try container.decodeIfPresent([Int].self, forKey: .heights) ?? []
        selectedHeight = try container.decodeIfPresent(Int.self, forKey: .selectedHeight)
        audioOnly = try container.decodeIfPresent(Bool.self, forKey: .audioOnly) ?? false
        audioFormat = try container.decodeIfPresent(String.self, forKey: .audioFormat) ?? "mp3"
        forceMP4 = try container.decodeIfPresent(Bool.self, forKey: .forceMP4) ?? true
        status = (try? container.decode(JobStatus.self, forKey: .status)) ?? .queued
        progress = try container.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        speed = try container.decodeIfPresent(String.self, forKey: .speed) ?? ""
        eta = try container.decodeIfPresent(String.self, forKey: .eta) ?? ""
        bytesDownloaded = try container.decodeIfPresent(Int64.self, forKey: .bytesDownloaded) ?? 0
        bytesTotal = try container.decodeIfPresent(Int64.self, forKey: .bytesTotal) ?? 0
        filePath = try container.decodeIfPresent(String.self, forKey: .filePath)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        finishedAt = try container.decodeIfPresent(Date.self, forKey: .finishedAt)
    }
}

enum EngineHint {
    enum Kind { case manifest, mediaFile, unknown }

    static func kind(of url: String) -> Kind {
        let lower = url.lowercased()
        let path = (URL(string: url)?.path ?? lower).lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".mpd") { return .manifest }
        if lower.contains(".m3u8") || lower.contains(".mpd") { return .manifest }
        let mediaExts = [".mp4", ".m4v", ".webm", ".mkv", ".mov", ".flv", ".ts",
                         ".mp3", ".m4a", ".aac", ".ogg", ".opus", ".wav", ".flac"]
        if mediaExts.contains(where: { path.hasSuffix($0) }) { return .mediaFile }
        return .unknown
    }
}

// MARK: - Guided browser candidates

struct MediaCandidate: Identifiable, Equatable {
    var id = UUID()
    var url: String
    var kind: String
    var page: String?
    var pageTitle: String?
    var note: String?
    var addedAt = Date()

    var typeLabel: String {
        let lower = url.lowercased()
        if lower.contains("mime=video") || lower.contains("mime%3dvideo") { return "VIDÉO" }
        if lower.contains("mime=audio") || lower.contains("mime%3daudio") { return "AUDIO" }
        let path = (URL(string: url)?.path ?? url).lowercased()
        if path.hasSuffix(".m3u8") { return "HLS" }
        if path.hasSuffix(".mpd") { return "DASH" }
        if path.hasSuffix(".mp4") || path.hasSuffix(".m4v") { return "MP4" }
        if path.hasSuffix(".webm") { return "WebM" }
        if path.hasSuffix(".mkv") { return "MKV" }
        if path.hasSuffix(".mov") { return "MOV" }
        if path.hasSuffix(".mp3") { return "MP3" }
        if path.hasSuffix(".m4a") { return "M4A" }
        if path.hasSuffix(".aac") { return "AAC" }
        if path.hasSuffix(".ogg") || path.hasSuffix(".opus") { return "OGG" }
        if path.hasSuffix(".wav") { return "WAV" }
        if path.hasSuffix(".flac") { return "FLAC" }
        return kind.uppercased()
    }

    var fileName: String {
        let name = (URL(string: url)?.lastPathComponent ?? url).removingPercentEncoding ?? url
        return name.isEmpty ? url : name
    }

    var originLabel: String {
        switch kind {
        case "fetch", "xhr": return "réseau"
        case "element": return "lecteur"
        case "link": return "lien"
        case "popup": return "pop-up"
        case "navigation": return "navigation"
        default: return kind
        }
    }
}

// MARK: - Guided bookmarks

struct GuidedBookmark: Codable, Equatable, Identifiable {
    var id = UUID()
    var url: String
    var title: String
    var addedAt = Date()
}

/// Links saved from the guided browser. Stored beside the queue and history,
/// so smoke runs stay in their temporary support folder.
final class BookmarkStore {
    static let shared = BookmarkStore()

    private(set) var items: [GuidedBookmark] = []

    private init() {
        load()
    }

    func contains(_ url: String) -> Bool {
        items.contains { $0.url == url }
    }

    /// Adds the page, or removes it when it is already saved.
    /// Returns true when the page is now bookmarked.
    @discardableResult
    func toggle(url: String, title: String) -> Bool {
        guard !url.isEmpty else { return false }
        if let index = items.firstIndex(where: { $0.url == url }) {
            items.remove(at: index)
            save()
            return false
        }
        items.insert(GuidedBookmark(url: url, title: title), at: 0)
        save()
        return true
    }

    func remove(url: String) {
        items.removeAll { $0.url == url }
        save()
    }

    func removeAll() {
        items.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: AppSettings.bookmarksFile),
              let decoded = try? JSONDecoder().decode([GuidedBookmark].self, from: data) else {
            items = []
            return
        }
        items = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(items) {
            try? data.write(to: AppSettings.bookmarksFile, options: .atomic)
        }
    }
}
