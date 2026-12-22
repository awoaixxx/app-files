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

struct FileItem: Identifiable, Decodable {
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

struct LogEntry: Identifiable, Decodable {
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

struct DailyStat: Decodable, Identifiable {
    var day: String
    var downloads: Int64
    var id: String { day }
}

struct DailyStatsResponse: Decodable { var days: [DailyStat] }

struct ServerSettings: Decodable {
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

struct RuleEntry: Identifiable, Decodable {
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

struct RulesResponse: Decodable {
    var blacklist: [RuleEntry]
    var whitelist: [RuleEntry]
}

struct Stats: Decodable {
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

// MARK: - Formatting

enum Fmt {
    static func size(_ bytes: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: bytes)
    }

    static func date(_ raw: String) -> String {
        if raw.isEmpty { return "" }
        // Unix timestamp (seconds or milliseconds)
        if let n = Double(raw), n > 1_000_000_000 {
            let secs = n > 10_000_000_000 ? n / 1000 : n
            return format(Date(timeIntervalSince1970: secs))
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return format(d) }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: raw) { return format(d) }
        // "yyyy-MM-dd HH:mm:ss" treated as UTC (D1 CURRENT_TIMESTAMP)
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = df.date(from: raw) { return format(d) }
        return raw.replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "")
    }

    private static func format(_ d: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: d)
    }
}
