import Foundation

// MARK: - Flexible decoding helpers (D1 may return 0/1 for booleans, numbers for ids)

extension KeyedDecodingContainer {
    func flexString(forKey key: Key) -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int64.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return String(Int64(d)) }
        return nil
    }
    func flexInt(forKey key: Key) -> Int64 {
        if let i = try? decodeIfPresent(Int64.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int64(d) }
        if let s = try? decodeIfPresent(String.self, forKey: key), let i = Int64(s) { return i }
        return 0
    }
    func flexBool(forKey key: Key) -> Bool {
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s == "1" || s.lowercased() == "true" }
        return false
    }
}

struct FileItem: Identifiable, Codable, Equatable {
    var id: String
    var filename: String
    var remark: String
    var size: Int64
    var contentType: String
    var downloadCount: Int64
    var perIPLimit: Int64
    var downloadDisabled: Bool
    var publicURL: String
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, filename, remark, size
        case contentType = "content_type"
        case downloadCount = "download_count"
        case perIPLimit = "per_ip_limit"
        case downloadDisabled = "download_disabled"
        case publicURL = "public_url"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(forKey: .id) ?? UUID().uuidString
        filename = c.flexString(forKey: .filename) ?? ""
        remark = c.flexString(forKey: .remark) ?? ""
        size = c.flexInt(forKey: .size)
        contentType = c.flexString(forKey: .contentType) ?? ""
        downloadCount = c.flexInt(forKey: .downloadCount)
        perIPLimit = c.flexInt(forKey: .perIPLimit)
        downloadDisabled = c.flexBool(forKey: .downloadDisabled)
        publicURL = c.flexString(forKey: .publicURL) ?? ""
        createdAt = c.flexString(forKey: .createdAt) ?? ""
    }

    var displayTitle: String { remark.isEmpty ? filename : remark }
    var isIPA: Bool { filename.lowercased().hasSuffix(".ipa") }
    var fileExtension: String { (filename as NSString).pathExtension.lowercased() }
}

struct FilesResponse: Decodable { var files: [FileItem] }

struct UploadInit: Decodable {
    var mode: String
    var fileID: String
    var uploadURL: String
    var method: String
    var headers: [String: String]
    var presignedEnabled: Bool
    var maxUploadBytes: Int64

    enum CodingKeys: String, CodingKey {
        case mode
        case fileID = "file_id"
        case uploadURL = "upload_url"
        case method, headers
        case presignedEnabled = "presigned_enabled"
        case maxUploadBytes = "max_upload_bytes"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.flexString(forKey: .mode) ?? "worker"
        fileID = c.flexString(forKey: .fileID) ?? ""
        uploadURL = c.flexString(forKey: .uploadURL) ?? ""
        method = c.flexString(forKey: .method) ?? "PUT"
        headers = (try? c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:]
        presignedEnabled = c.flexBool(forKey: .presignedEnabled)
        maxUploadBytes = c.flexInt(forKey: .maxUploadBytes)
    }
}

struct ResetLinkResponse: Decodable {
    var publicURL: String
    enum CodingKeys: String, CodingKey { case publicURL = "public_url" }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        publicURL = c.flexString(forKey: .publicURL) ?? ""
    }
}

struct OneTimeResponse: Decodable {
    var id: String
    var url: String
    enum CodingKeys: String, CodingKey { case id, url }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(forKey: .id) ?? ""
        url = c.flexString(forKey: .url) ?? ""
    }
}

struct InstallLinkResponse: Decodable {
    var installURL: String
    var bundleID: String
    var version: String
    var title: String
    enum CodingKeys: String, CodingKey {
        case installURL = "install_url"
        case bundleID = "bundle_id"
        case version, title
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        installURL = c.flexString(forKey: .installURL) ?? ""
        bundleID = c.flexString(forKey: .bundleID) ?? ""
        version = c.flexString(forKey: .version) ?? ""
        title = c.flexString(forKey: .title) ?? ""
    }
}

struct LogEntry: Identifiable, Codable {
    var id: String
    var fileID: String
    var filename: String
    var ip: String
    var country: String
    var region: String
    var city: String
    var org: String
    var asn: String
    var ua: String
    var allowed: Bool
    var reason: String
    var linkType: String
    var eventType: String
    var size: Int64
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case fileID = "file_id"
        case filename, ip, country, region, city, org, asn, ua, allowed, reason, size
        case linkType = "link_type"
        case eventType = "event_type"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(forKey: .id) ?? UUID().uuidString
        fileID = c.flexString(forKey: .fileID) ?? ""
        filename = c.flexString(forKey: .filename) ?? ""
        ip = c.flexString(forKey: .ip) ?? ""
        country = c.flexString(forKey: .country) ?? ""
        region = c.flexString(forKey: .region) ?? ""
        city = c.flexString(forKey: .city) ?? ""
        org = c.flexString(forKey: .org) ?? ""
        asn = c.flexString(forKey: .asn) ?? ""
        ua = c.flexString(forKey: .ua) ?? ""
        allowed = c.flexBool(forKey: .allowed)
        reason = c.flexString(forKey: .reason) ?? ""
        linkType = c.flexString(forKey: .linkType) ?? ""
        eventType = c.flexString(forKey: .eventType) ?? (allowed ? "download" : "blocked")
        size = c.flexInt(forKey: .size)
        createdAt = c.flexString(forKey: .createdAt) ?? ""
    }
}

extension LogEntry {
    var locationText: String {
        var parts: [String] = []
        for part in [country, region, city] where !part.isEmpty && !parts.contains(part) {
            parts.append(part)
        }
        return parts.joined(separator: " ")
    }
}

struct LogsResponse: Decodable { var logs: [LogEntry] }

struct DailyStat: Codable, Identifiable {
    var day: String
    var downloads: Int64
    var id: String { day }

    enum CodingKeys: String, CodingKey {
        case day, downloads
    }
}

struct DailyStatsResponse: Decodable { var days: [DailyStat] }

struct ServerSettings: Codable {
    var downloadsDisabled: Bool
    var whitelistOnly: Bool
    var siteClosed: Bool
    var storageBytes: Int64
    var fileCount: Int64

    enum CodingKeys: String, CodingKey {
        case downloadsDisabled = "downloads_disabled"
        case whitelistOnly = "whitelist_only"
        case siteClosed = "site_closed"
        case storageBytes = "storage_bytes"
        case fileCount = "file_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        downloadsDisabled = c.flexBool(forKey: .downloadsDisabled)
        whitelistOnly = c.flexBool(forKey: .whitelistOnly)
        siteClosed = c.flexBool(forKey: .siteClosed)
        storageBytes = c.flexInt(forKey: .storageBytes)
        fileCount = c.flexInt(forKey: .fileCount)
    }
}

struct RuleEntry: Identifiable, Codable {
    var ip: String
    var remark: String
    var createdAt: String
    var id: String { ip }

    enum CodingKeys: String, CodingKey {
        case ip, remark
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ip = c.flexString(forKey: .ip) ?? ""
        remark = c.flexString(forKey: .remark) ?? ""
        createdAt = c.flexString(forKey: .createdAt) ?? ""
    }
}

struct RulesResponse: Codable {
    var blacklist: [RuleEntry]
    var whitelist: [RuleEntry]
}

struct Stats: Codable {
    var totalDownloads: Int64
    var totalBlocked: Int64
    var storageBytes: Int64
    var fileCount: Int64

    enum CodingKeys: String, CodingKey {
        case totalDownloads = "total_downloads"
        case totalBlocked = "total_blocked"
        case storageBytes = "storage_bytes"
        case fileCount = "file_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalDownloads = c.flexInt(forKey: .totalDownloads)
        totalBlocked = c.flexInt(forKey: .totalBlocked)
        storageBytes = c.flexInt(forKey: .storageBytes)
        fileCount = c.flexInt(forKey: .fileCount)
    }
}

struct PingResponse: Decodable {
    var ok: Bool
    enum CodingKeys: String, CodingKey { case ok }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.flexBool(forKey: .ok)
    }
}

// MARK: - Lightweight disk cache for instant launch

enum LocalCache {
    private static let folderName = "appfiles-cache"

    private static var rootURL: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func fileURL(key: String, scope: String) -> URL {
        let safeScope = scope.replacingOccurrences(of: #"[^a-zA-Z0-9_-]"#, with: "_", options: .regularExpression)
        let safeKey = key.replacingOccurrences(of: #"[^a-zA-Z0-9_-]"#, with: "_", options: .regularExpression)
        let prefix = safeScope.isEmpty ? "default" : String(safeScope.prefix(48))
        return rootURL.appendingPathComponent("\(prefix)__\(safeKey).json")
    }

    static func save<T: Encodable>(_ value: T, key: String, scope: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let url = fileURL(key: key, scope: scope)
        try? data.write(to: url, options: [.atomic])
    }

    static func load<T: Decodable>(_ type: T.Type, key: String, scope: String) -> T? {
        let url = fileURL(key: key, scope: scope)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func clearAll() {
        try? FileManager.default.removeItem(at: rootURL)
    }

    static func cacheSizeBytes() -> Int64 {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for item in items {
            if let size = (try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

// MARK: - Formatting

enum Fmt {
    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let utcSQLFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private static let displayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM-dd HH:mm"
        return df
    }()

    static func size(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: bytes)
    }

    static func parseDate(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        if let n = Double(raw), n > 1_000_000_000 {
            let secs = n > 10_000_000_000 ? n / 1000 : n
            return Date(timeIntervalSince1970: secs)
        }
        if let d = isoFrac.date(from: raw) { return d }
        if let d = isoPlain.date(from: raw) { return d }
        if let d = utcSQLFormatter.date(from: raw) { return d }
        return nil
    }

    static func date(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        if let d = parseDate(raw) { return displayFormatter.string(from: d) }
        return raw.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "")
    }

    static func fileSymbol(for filename: String) -> String {
        let ext = (filename as NSString).pathExtension.lowercased()
        switch ext {
        case "ipa": return "app.badge.fill"
        case "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz": return "doc.zipper"
        case "pdf": return "doc.richtext.fill"
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "svg": return "photo.fill"
        case "mp4", "mov", "mkv", "avi", "webm", "m4v": return "film.fill"
        case "mp3", "m4a", "wav", "flac", "aac", "ogg": return "waveform"
        case "txt", "md", "json", "xml", "yaml", "yml", "csv", "log", "conf", "list": return "doc.text.fill"
        case "deb", "dmg", "pkg", "apk", "exe", "msi": return "shippingbox.fill"
        default: return "doc.fill"
        }
    }

    static func isValidIPOrCIDR(_ input: String) -> Bool {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        let ip = String(parts[0])
        var v4 = in_addr()
        var v6 = in6_addr()
        let isV4 = ip.withCString { inet_pton(AF_INET, $0, &v4) == 1 }
        let isV6 = ip.withCString { inet_pton(AF_INET6, $0, &v6) == 1 }
        guard isV4 || isV6 else { return false }
        if parts.count == 2 {
            guard let prefix = Int(parts[1]) else { return false }
            let maxPrefix = isV4 ? 32 : 128
            return (0...maxPrefix).contains(prefix)
        }
        return true
    }
}
