import Foundation

struct PersistedUploadTask: Codable, Identifiable {
    var itemID: String
    var taskIdentifier: Int
    var fileID: String
    var mode: String
    var filename: String
    var remark: String
    var size: Int64
    var tempFilePath: String
    var serverBaseURL: String
    var state: String // "uploading" | "awaiting_complete"
    var progress: Double

    var id: String { itemID }
}

/// Manages a single background `URLSession` so file uploads continue while the
/// app is backgrounded, locked, or suspended by iOS. Task metadata is persisted
/// to Application Support so relaunches reconnect to active tasks and can
/// complete presigned R2 uploads (`/complete`) even after the app wakes from
/// suspension.
final class BackgroundUploader: NSObject {
    static let sessionIdentifier = "com.sry.appfiles.upload"
    static let shared = BackgroundUploader()

    var onProgress: ((String, Double) -> Void)?
    var onCompleted: ((String, Result<Void, Error>) -> Void)?
    var onAwaitingComplete: ((String, String) -> Void)?

    /// Stored completion handler supplied by iOS when waking the app for
    /// background URLSession events. Called once both session events and any
    /// triggered `/complete` requests finish.
    func setBackgroundCompletionHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        _backgroundCompletionHandler = handler
        let shouldFinish = finishedSessionEvents && inFlightCompletions == 0
        lock.unlock()
        if shouldFinish { flushBackgroundCompletionHandler() }
    }

    private let lock = NSLock()
    private var _backgroundCompletionHandler: (() -> Void)?
    private var records: [String: PersistedUploadTask] = [:] // keyed by itemID
    private var responseBuffers: [Int: Data] = [:] // keyed by taskIdentifier
    private var activeTasks: [String: URLSessionUploadTask] = [:] // keyed by itemID
    private var finishedSessionEvents = false
    private var inFlightCompletions = 0
    private var session: URLSession!

    private let storeURL: URL
    let pendingDirURL: URL

    private override init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let baseDir = appSupport.appendingPathComponent("AppFiles", isDirectory: true)
        let pendingDir = baseDir.appendingPathComponent("pending-uploads", isDirectory: true)
        try? fm.createDirectory(at: pendingDir, withIntermediateDirectories: true)
        self.storeURL = baseDir.appendingPathComponent("background-uploads.json")
        self.pendingDirURL = pendingDir
        super.init()

        loadRecords()

        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.shouldUseExtendedBackgroundIdleMode = true
        config.timeoutIntervalForRequest = 3600
        config.timeoutIntervalForResource = 604800 // 7 days
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)

        reconcileWithSession()
    }

    // MARK: - Persistence

    private func loadRecords() {
        guard let data = try? Data(contentsOf: storeURL),
              let list = try? JSONDecoder().decode([PersistedUploadTask].self, from: data) else {
            return
        }
        lock.lock()
        records = Dictionary(uniqueKeysWithValues: list.map { ($0.itemID, $0) })
        lock.unlock()
    }

    private func saveRecordsLocked() {
        let list = Array(records.values)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: storeURL, options: [.atomic])
    }

    func allRecords() -> [PersistedUploadTask] {
        lock.lock()
        let list = Array(records.values)
        lock.unlock()
        return list
    }

    func record(for itemID: String) -> PersistedUploadTask? {
        lock.lock()
        let r = records[itemID]
        lock.unlock()
        return r
    }

    func removeRecord(itemID: String) {
        lock.lock()
        records.removeValue(forKey: itemID)
        activeTasks.removeValue(forKey: itemID)
        saveRecordsLocked()
        lock.unlock()
    }

    /// Moves a source sandbox file into Application Support so iOS does not
    /// purge it from `tmp/` while an upload runs in the background.
    func stageFileIfNeeded(from url: URL, filename: String) throws -> URL {
        let fm = FileManager.default
        if url.path.hasPrefix(pendingDirURL.path) && fm.fileExists(atPath: url.path) {
            return url
        }
        let safeName = filename.replacingOccurrences(of: "/", with: "_")
        let dest = pendingDirURL.appendingPathComponent("\(UUID().uuidString)-\(safeName)")
        if url.path.hasPrefix(NSHomeDirectory()) {
            do {
                try fm.moveItem(at: url, to: dest)
            } catch {
                try fm.copyItem(at: url, to: dest)
                try? fm.removeItem(at: url)
            }
        } else {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            try fm.copyItem(at: url, to: dest)
        }
        return dest
    }

    // MARK: - Task lifecycle

    func startUpload(
        itemID: String,
        fileID: String,
        mode: String,
        filename: String,
        remark: String,
        size: Int64,
        fileURL: URL,
        request: URLRequest,
        serverBaseURL: String
    ) {
        lock.lock()
        finishedSessionEvents = false
        lock.unlock()

        let task = session.uploadTask(with: request, fromFile: fileURL)
        task.taskDescription = itemID

        let rec = PersistedUploadTask(
            itemID: itemID,
            taskIdentifier: task.taskIdentifier,
            fileID: fileID,
            mode: mode,
            filename: filename,
            remark: remark,
            size: size,
            tempFilePath: fileURL.path,
            serverBaseURL: serverBaseURL,
            state: "uploading",
            progress: 0
        )

        lock.lock()
        records[itemID] = rec
        activeTasks[itemID] = task
        saveRecordsLocked()
        lock.unlock()

        task.resume()
    }

    func cancel(itemID: String) {
        lock.lock()
        let task = activeTasks.removeValue(forKey: itemID)
        let rec = records.removeValue(forKey: itemID)
        saveRecordsLocked()
        lock.unlock()

        if let task {
            task.cancel()
        } else if let rec {
            let targetID = rec.taskIdentifier
            session.getTasksWithCompletionHandler { _, uploadTasks, _ in
                uploadTasks.first(where: { $0.taskIdentifier == targetID })?.cancel()
            }
        }
    }

    func cancelAll() {
        let ids = allRecords().map { $0.itemID }
        for id in ids {
            cancel(itemID: id)
        }
    }

    /// Reconciles persisted records with whatever tasks `nsurlsessiond` still
    /// holds after an app relaunch.
    func reconcileWithSession() {
        session.getTasksWithCompletionHandler { [weak self] _, uploadTasks, _ in
            guard let self else { return }
            self.lock.lock()
            for task in uploadTasks {
                let itemID = task.taskDescription
                    ?? self.records.values.first(where: { $0.taskIdentifier == task.taskIdentifier })?.itemID
                if let itemID {
                    self.activeTasks[itemID] = task
                }
            }
            self.lock.unlock()
        }
    }

    /// Retries `/complete` for a presigned upload whose R2 PUT already
    /// succeeded. Uses saved Keychain credentials so it works even after the
    /// app is relaunched into the background.
    func performComplete(itemID: String) {
        guard let rec = record(for: itemID) else { return }
        guard let server = Keychain.get("server"), !server.isEmpty,
              let token = Keychain.get("token"), !token.isEmpty else {
            notifyCompleted(itemID: itemID, result: .failure(APIError(message: "文件已直传 R2，但缺少服务器配置，无法完成确认。")))
            return
        }

        lock.lock()
        inFlightCompletions += 1
        lock.unlock()

        let client = APIClient(server: server, token: token)
        Task { [weak self] in
            defer {
                self?.completionFinished()
            }
            do {
                try await client.completeUpload(fileID: rec.fileID)
                self?.removeRecord(itemID: itemID)
                try? FileManager.default.removeItem(atPath: rec.tempFilePath)
                self?.notifyCompleted(itemID: itemID, result: .success(()))
            } catch {
                self?.notifyCompleted(
                    itemID: itemID,
                    result: .failure(APIError(message: "文件已直传 R2，但完成确认失败：\(errorText(error))。可点重试仅确认入库，无需重传。"))
                )
            }
        }
    }

    private func completionFinished() {
        lock.lock()
        inFlightCompletions = max(0, inFlightCompletions - 1)
        let shouldFlush = finishedSessionEvents && inFlightCompletions == 0 && _backgroundCompletionHandler != nil
        lock.unlock()
        if shouldFlush {
            flushBackgroundCompletionHandler()
        }
    }

    private func flushBackgroundCompletionHandler() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let handler = self._backgroundCompletionHandler
            self._backgroundCompletionHandler = nil
            self.finishedSessionEvents = false
            self.lock.unlock()
            handler?()
        }
    }

    private func notifyProgress(itemID: String, fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        lock.lock()
        if var rec = records[itemID] {
            rec.progress = clamped
            records[itemID] = rec
        }
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onProgress?(itemID, clamped)
        }
    }

    private func notifyCompleted(itemID: String, result: Result<Void, Error>) {
        DispatchQueue.main.async { [weak self] in
            self?.onCompleted?(itemID, result)
        }
    }

    private func dropPendingBackendRecordIfNeeded(fileID: String) {
        guard !fileID.isEmpty,
              let server = Keychain.get("server"), !server.isEmpty,
              let token = Keychain.get("token"), !token.isEmpty else { return }
        let client = APIClient(server: server, token: token)
        Task {
            try? await client.deleteFile(id: fileID)
        }
    }
}

// MARK: - URLSession delegates

extension BackgroundUploader: URLSessionTaskDelegate, URLSessionDataDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        guard let itemID = resolveItemID(for: task) else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        notifyProgress(itemID: itemID, fraction: fraction)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        var buf = responseBuffers[dataTask.taskIdentifier] ?? Data()
        if buf.count < 65_536 {
            let remaining = 65_536 - buf.count
            buf.append(data.prefix(remaining))
            responseBuffers[dataTask.taskIdentifier] = buf
        }
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let data = responseBuffers.removeValue(forKey: task.taskIdentifier) ?? Data()
        let itemID = resolveItemIDLocked(for: task)
        if let itemID {
            activeTasks.removeValue(forKey: itemID)
        }
        let rec = itemID.flatMap { records[$0] }
        lock.unlock()

        guard let itemID, let rec else { return }

        if let error {
            let cancelled = error is CancellationError || (error as? URLError)?.code == .cancelled
            if cancelled {
                dropPendingBackendRecordIfNeeded(fileID: rec.fileID)
                removeRecord(itemID: itemID)
                notifyCompleted(itemID: itemID, result: .failure(CancellationError()))
            } else {
                dropPendingBackendRecordIfNeeded(fileID: rec.fileID)
                removeRecord(itemID: itemID)
                notifyCompleted(itemID: itemID, result: .failure(APIError(message: "上传失败：\(errorText(error))")))
            }
            return
        }

        if let response = task.response {
            do {
                try APIClient.validate(response: response, data: data)
            } catch {
                dropPendingBackendRecordIfNeeded(fileID: rec.fileID)
                removeRecord(itemID: itemID)
                if let e = error as? APIError, e.message.contains("上传上限") {
                    notifyCompleted(itemID: itemID, result: .failure(e))
                } else {
                    notifyCompleted(itemID: itemID, result: .failure(APIError(message: "上传失败：\(errorText(error))")))
                }
                return
            }
        }

        if rec.mode == "presigned" {
            lock.lock()
            if var updated = records[itemID] {
                updated.state = "awaiting_complete"
                updated.progress = 1
                records[itemID] = updated
                saveRecordsLocked()
            }
            lock.unlock()
            DispatchQueue.main.async { [weak self] in
                self?.onAwaitingComplete?(itemID, rec.fileID)
            }
            performComplete(itemID: itemID)
        } else {
            removeRecord(itemID: itemID)
            try? FileManager.default.removeItem(atPath: rec.tempFilePath)
            notifyCompleted(itemID: itemID, result: .success(()))
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        finishedSessionEvents = true
        let shouldFlush = inFlightCompletions == 0 && _backgroundCompletionHandler != nil
        lock.unlock()
        if shouldFlush {
            flushBackgroundCompletionHandler()
        }
    }

    private func resolveItemID(for task: URLSessionTask) -> String? {
        lock.lock()
        let id = resolveItemIDLocked(for: task)
        lock.unlock()
        return id
    }

    private func resolveItemIDLocked(for task: URLSessionTask) -> String? {
        if let desc = task.taskDescription, !desc.isEmpty { return desc }
        return records.values.first(where: { $0.taskIdentifier == task.taskIdentifier })?.itemID
    }
}
