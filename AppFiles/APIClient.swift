import Foundation
import UniformTypeIdentifiers

struct APIError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

final class APIClient {
    let baseURL: String  // no trailing slash
    let token: String

    init(server: String, token: String) {
        var s = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        baseURL = s
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func absolute(_ pathOrURL: String) -> String {
        if pathOrURL.lowercased().hasPrefix("http://") || pathOrURL.lowercased().hasPrefix("https://") {
            return pathOrURL
        }
        if pathOrURL.hasPrefix("/") { return baseURL + pathOrURL }
        return baseURL + "/" + pathOrURL
    }

    private func isSameOrigin(as url: URL) -> Bool {
        guard let base = URL(string: baseURL),
              let baseScheme = base.scheme?.lowercased(),
              let baseHost = base.host?.lowercased(),
              let urlScheme = url.scheme?.lowercased(),
              let urlHost = url.host?.lowercased() else {
            return false
        }
        let basePort = base.port ?? (baseScheme == "https" ? 443 : 80)
        let urlPort = url.port ?? (urlScheme == "https" ? 443 : 80)
        return baseScheme == urlScheme && baseHost == urlHost && basePort == urlPort
    }

    private func encodeSegment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    // MARK: - Core request

    func requestData(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let url = URL(string: absolute(path)) else {
            throw APIError(message: "服务器地址无效")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        if isSameOrigin(as: url) {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("AppFiles/1.11 (iOS)", forHTTPHeaderField: "User-Agent")
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        try check(response: response, data: data)
        return data
    }

    func request<T: Decodable>(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> T {
        let data = try await requestData(path, method: method, body: body)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            let preview = (String(data: data, encoding: .utf8) ?? "").prefix(200)
            throw APIError(message: "响应解析失败：\(preview)")
        }
    }

    private func check(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let msg = obj["message"] as? String, !msg.isEmpty {
                    throw APIError(message: msg)
                }
                if let msg = obj["error"] as? String, !msg.isEmpty,
                   msg != "file_too_large_worker_relay" {
                    throw APIError(message: msg)
                }
            }
            if http.statusCode == 413 {
                throw APIError(message: "文件超过当前上传上限 100MB（Worker 中转模式）。预签名直传未启用：需在 Cloudflare 面板创建 R2 API Token 并配置 Worker secret 后才能传大文件。")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw APIError(message: "令牌无效或无权限（HTTP \(http.statusCode)）")
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            throw APIError(message: "请求失败 HTTP \(http.statusCode) \(text.prefix(200))")
        }
    }

    // MARK: - Endpoints

    func ping() async throws -> Bool {
        let r: PingResponse = try await request("/api/v1/ping")
        return r.ok
    }

    func listFiles() async throws -> [FileItem] {
        let r: FilesResponse = try await request("/api/v1/files")
        return r.files
    }

    func deleteFile(id: String) async throws {
        _ = try await requestData("/api/v1/files/\(encodeSegment(id))", method: "DELETE")
    }

    func patchFile(id: String, fields: [String: Any]) async throws {
        _ = try await requestData("/api/v1/files/\(encodeSegment(id))", method: "PATCH", body: fields)
    }

    func resetLink(id: String) async throws -> String {
        let r: ResetLinkResponse = try await request("/api/v1/files/\(encodeSegment(id))/reset-link", method: "POST", body: [:])
        return absolute(r.publicURL)
    }

    func oneTimeLink(id: String) async throws -> String {
        let r: OneTimeResponse = try await request("/api/v1/files/\(encodeSegment(id))/one-time", method: "POST", body: [:])
        return absolute(r.url)
    }

    func installLink(id: String) async throws -> InstallLinkResponse {
        try await request("/api/v1/files/\(encodeSegment(id))/install-link", method: "POST", body: [:])
    }

    func logs(fileID: String? = nil, type: String = "all", limit: Int = 100) async throws -> [LogEntry] {
        var path = "/api/v1/logs?limit=\(limit)&type=\(encodeSegment(type))"
        if let fileID, !fileID.isEmpty {
            path += "&file_id=\(encodeSegment(fileID))"
        }
        let r: LogsResponse = try await request(path)
        return r.logs
    }

    func settings() async throws -> ServerSettings {
        try await request("/api/v1/settings")
    }

    func patchSettings(fields: [String: Any]) async throws {
        _ = try await requestData("/api/v1/settings", method: "PATCH", body: fields)
    }

    func rules() async throws -> RulesResponse {
        try await request("/api/v1/rules")
    }

    func addRule(list: String, ip: String, remark: String) async throws {
        _ = try await requestData("/api/v1/rules", method: "POST",
                                  body: ["list": list, "ip": ip, "remark": remark])
    }

    func deleteRule(list: String, ip: String) async throws {
        _ = try await requestData("/api/v1/rules", method: "DELETE",
                                  body: ["list": list, "ip": ip])
    }

    func dailyStats(days: Int = 14) async throws -> [DailyStat] {
        let r: DailyStatsResponse = try await request("/api/v1/stats/daily?days=\(days)")
        return r.days
    }

    func stats() async throws -> Stats {
        try await request("/api/v1/stats")
    }

    // MARK: - Upload (presigned or worker, with progress, file-URL based)

    func upload(fileURL: URL, filename: String, remark: String,
                progress: @escaping (Double) -> Void) async throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let ext = (filename as NSString).pathExtension
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"

        let initResp: UploadInit
        do {
            initResp = try await request("/api/v1/files/upload-init", method: "POST", body: [
                "filename": filename,
                "remark": remark,
                "size": size,
                "content_type": mime,
            ])
        } catch {
            // Oversize (413) already carries a clear message; pass it through.
            if let e = error as? APIError, e.message.contains("上传上限") { throw e }
            throw APIError(message: "创建上传任务失败：\(errorText(error))")
        }

        // Clear oversize message instead of a generic failure. The backend
        // also rejects at upload-init; this covers older backends too.
        let maxBytes = initResp.maxUploadBytes > 0 ? initResp.maxUploadBytes : 100_000_000
        if size > maxBytes {
            if !initResp.fileID.isEmpty {
                try? await deleteFile(id: initResp.fileID)  // drop pending record
            }
            if initResp.mode == "presigned" || initResp.presignedEnabled {
                throw APIError(message: "「\(filename)」\(Fmt.size(size)) 超过预签名直传单文件上限 \(Fmt.size(maxBytes))")
            }
            throw APIError(message: "「\(filename)」\(Fmt.size(size)) 超过当前上传上限 \(Fmt.size(maxBytes))（Worker 中转模式）。预签名直传未启用：需在 Cloudflare 面板创建 R2 API Token 并配置 Worker secret 后才能传大文件。")
        }

        guard let uploadURL = URL(string: absolute(initResp.uploadURL)) else {
            throw APIError(message: "上传地址无效：\(initResp.uploadURL)")
        }
        var req = URLRequest(url: uploadURL)
        req.httpMethod = initResp.method.isEmpty ? "PUT" : initResp.method
        req.setValue("AppFiles/1.11 (iOS)", forHTTPHeaderField: "User-Agent")
        for (k, v) in initResp.headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        if initResp.mode == "worker" {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue(mime, forHTTPHeaderField: "Content-Type")
            }
        }
        // presigned: no Authorization header (would break the signature)

        do {
            let (data, response) = try await UploadTask.run(request: req, fileURL: fileURL, progress: progress)
            try check(response: response, data: data)
        } catch {
            if !initResp.fileID.isEmpty {
                try? await deleteFile(id: initResp.fileID)  // drop pending record
            }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw error
            }
            if let e = error as? APIError, e.message.contains("上传上限") { throw e }
            throw APIError(message: "上传失败：\(errorText(error))")
        }

        if initResp.mode == "presigned" {
            do {
                _ = try await requestData("/api/v1/files/\(encodeSegment(initResp.fileID))/complete", method: "POST", body: [:])
            } catch {
                throw APIError(message: "文件已直传 R2，但完成确认失败：\(errorText(error))。请刷新文件列表确认，不要重复上传。")
            }
        }
    }
}

// MARK: - Upload task with progress delegate

private final class UploadTask: NSObject, URLSessionTaskDelegate, URLSessionDataDelegate {
    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var received = Data()
    private let onProgress: (Double) -> Void
    private var session: URLSession?
    private var task: URLSessionUploadTask?
    private var cancelRequested = false
    private let lock = NSLock()

    private init(progress: @escaping (Double) -> Void) {
        onProgress = progress
    }

    static func run(request: URLRequest, fileURL: URL,
                    progress: @escaping (Double) -> Void) async throws -> (Data, URLResponse) {
        let helper = UploadTask(progress: progress)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                helper.start(request: request, fileURL: fileURL, continuation: cont)
            }
        } onCancel: {
            helper.cancel()
        }
    }

    private func start(request: URLRequest, fileURL: URL,
                       continuation: CheckedContinuation<(Data, URLResponse), Error>) {
        lock.lock()
        self.continuation = continuation
        let alreadyCancelled = cancelRequested
        lock.unlock()
        if alreadyCancelled {
            finish(.failure(CancellationError()))
            return
        }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 3600
        config.timeoutIntervalForResource = 7200
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.uploadTask(with: request, fromFile: fileURL)
        lock.lock()
        self.task = task
        let cancelled = cancelRequested
        lock.unlock()
        task.resume()
        if cancelled { task.cancel() }
    }

    private func cancel() {
        lock.lock()
        cancelRequested = true
        let task = self.task
        lock.unlock()
        task?.cancel()
    }

    private func finish(_ result: Result<(Data, URLResponse), Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        guard let cont else { return }
        switch result {
        case .success(let value): cont.resume(returning: value)
        case .failure(let error): cont.resume(throwing: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        DispatchQueue.main.async { self.onProgress(min(max(fraction, 0), 1)) }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        received.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if let error {
            finish(.failure(error))
        } else if let response = task.response {
            finish(.success((received, response)))
        } else {
            finish(.failure(APIError(message: "上传无响应")))
        }
    }
}
