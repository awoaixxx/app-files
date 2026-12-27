import Foundation
import Combine

enum UploadStatus: Equatable {
    case waiting
    case preparing
    case uploading
    case done
    case failed(String)
    case cancelled

    var isActive: Bool {
        switch self {
        case .waiting, .preparing, .uploading: return true
        case .done, .failed, .cancelled: return false
        }
    }
}

struct UploadItem: Identifiable {
    let id: UUID
    var filename: String
    var remark: String = ""
    var size: Int64
    var status: UploadStatus = .waiting
    var progress: Double = 0
    var sourceURL: URL
    var tempURL: URL?

    init(
        id: UUID = UUID(),
        filename: String,
        remark: String = "",
        size: Int64,
        status: UploadStatus = .waiting,
        progress: Double = 0,
        sourceURL: URL,
        tempURL: URL? = nil
    ) {
        self.id = id
        self.filename = filename
        self.remark = remark
        self.size = size
        self.status = status
        self.progress = progress
        self.sourceURL = sourceURL
        self.tempURL = tempURL
    }
}

/// Serial upload queue shown as a floating card, backed by `BackgroundUploader`
/// (`URLSessionConfiguration.background`) so uploads continue even when the app
/// is backgrounded, locked, or suspended. Picked files first go through the
/// remark prompt, then are staged under Application Support (so iOS won't purge
/// them from `tmp/` during background transfers). When everything succeeds the
/// card shows a done state for ~2 seconds and dismisses itself; if any item
/// failed it stays until retried successfully or closed manually.
@MainActor
final class UploadManager: ObservableObject {
    static let shared = UploadManager()

    @Published var items: [UploadItem] = []
    var onFileUploaded: (() -> Void)?

    private var preparing = false
    private var prepareTask: Task<Void, Never>?
    private var autoDismissTask: Task<Void, Never>?
    private var cancelRequested = false
    private var lastClient: APIClient?
    private let bg = BackgroundUploader.shared

    private init() {
        bindBackgroundUploader()
        restorePersistedTasks()
    }

    private func bindBackgroundUploader() {
        bg.onProgress = { [weak self] itemID, fraction in
            Task { @MainActor [weak self] in
                guard let self,
                      let uuid = UUID(uuidString: itemID),
                      let cur = self.items.first(where: { $0.id == uuid }),
                      cur.status == .uploading,
                      abs(cur.progress - fraction) >= 0.005 || fraction >= 1 else { return }
                self.update(id: uuid) { $0.progress = fraction }
            }
        }

        bg.onAwaitingComplete = { [weak self] itemID, _ in
            Task { @MainActor [weak self] in
                guard let self, let uuid = UUID(uuidString: itemID) else { return }
                self.update(id: uuid) { $0.progress = 1 }
            }
        }

        bg.onCompleted = { [weak self] itemID, result in
            Task { @MainActor [weak self] in
                guard let self, let uuid = UUID(uuidString: itemID) else { return }
                switch result {
                case .success:
                    self.update(id: uuid) {
                        $0.status = .done
                        $0.progress = 1
                        $0.tempURL = nil
                    }
                    self.onFileUploaded?()
                case .failure(let error):
                    let cancelled = self.cancelRequested || error is CancellationError
                        || (error as? URLError)?.code == .cancelled
                    if cancelled {
                        let tmp = self.items.first(where: { $0.id == uuid })?.tempURL
                        self.update(id: uuid) { $0.status = .cancelled }
                        self.discardTemp(id: uuid, tempURL: tmp)
                    } else {
                        // Keep the staged file so retry does not need the picker again.
                        self.update(id: uuid) { $0.status = .failed(errorText(error)) }
                    }
                }
                self.processNext()
                self.scheduleAutoDismissIfNeeded()
            }
        }
    }

    private func restorePersistedTasks() {
        let persisted = bg.allRecords()
        guard !persisted.isEmpty else { return }

        if lastClient == nil,
           let server = Keychain.get("server"), !server.isEmpty,
           let token = Keychain.get("token"), !token.isEmpty {
            lastClient = APIClient(server: server, token: token)
        }

        for rec in persisted {
            guard let uuid = UUID(uuidString: rec.itemID),
                  !items.contains(where: { $0.id == uuid }) else { continue }
            let fileURL = URL(fileURLWithPath: rec.tempFilePath)
            let item = UploadItem(
                id: uuid,
                filename: rec.filename,
                remark: rec.remark,
                size: rec.size,
                status: .uploading,
                progress: rec.progress,
                sourceURL: fileURL,
                tempURL: FileManager.default.fileExists(atPath: fileURL.path) ? fileURL : nil
            )
            items.append(item)
            if rec.state == "awaiting_complete" {
                bg.performComplete(itemID: rec.itemID)
            }
        }
    }

    var isActive: Bool { items.contains { $0.status.isActive } }
    var hasFinished: Bool { items.contains { !$0.status.isActive } }
    var failedCount: Int { items.filter { if case .failed = $0.status { return true }; return false }.count }
    var hasFailed: Bool { failedCount > 0 }
    /// Queue finished with no failures (all done, or done + user-cancelled).
    var isAllSucceeded: Bool { !items.isEmpty && !isActive && !hasFailed }
    var currentItem: UploadItem? {
        items.first { $0.status == .uploading || $0.status == .preparing }
            ?? items.first { $0.status == .waiting }
    }

    /// Byte-weighted overall progress across the whole queue.
    var overallProgress: Double {
        let total = items.reduce(Int64(0)) { $0 + max($1.size, 1) }
        guard total > 0 else { return 0 }
        var done: Double = 0
        for item in items {
            let w = Double(max(item.size, 1))
            switch item.status {
            case .done: done += w
            case .uploading: done += w * item.progress
            case .preparing: done += w * 0.01
            default: break
            }
        }
        return min(max(done / Double(total), 0), 1)
    }

    var activeCount: Int { items.filter { $0.status.isActive }.count }
    var doneCount: Int { items.filter { $0.status == .done }.count }

    func enqueue(entries: [(url: URL, remark: String)], client: APIClient) {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        lastClient = client
        cancelRequested = false

        for entry in entries {
            let url = entry.url
            let scoped = url.startAccessingSecurityScopedResource()
            var size: Int64 = 0
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if exists && !isDir.boolValue,
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let n = attrs[.size] as? NSNumber {
                size = n.int64Value
            }
            if scoped { url.stopAccessingSecurityScopedResource() }
            var item = UploadItem(filename: url.lastPathComponent,
                                  remark: entry.remark,
                                  size: size, sourceURL: url)
            let isOwnedCopy = url.path.hasPrefix(NSHomeDirectory())
            if isOwnedCopy && exists && !isDir.boolValue {
                item.tempURL = url
            }
            if !exists {
                item.status = .failed("读取文件失败：文件不存在，请重新选择")
            } else if isDir.boolValue {
                item.status = .failed("不支持上传文件夹，请选择文件")
                if isOwnedCopy { try? FileManager.default.removeItem(at: url) }
            }
            items.append(item)
        }
        processNext()
        scheduleAutoDismissIfNeeded()
    }

    func retry(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        autoDismissTask?.cancel()
        autoDismissTask = nil
        cancelRequested = false

        // If the R2 PUT already finished and only `/complete` failed, retry completion only.
        if let rec = bg.record(for: id.uuidString), rec.state == "awaiting_complete" {
            items[idx].status = .uploading
            items[idx].progress = 1
            bg.performComplete(itemID: id.uuidString)
            return
        }

        items[idx].status = .waiting
        items[idx].progress = 0
        processNext()
    }

    func cancelAll() {
        cancelRequested = true
        for idx in items.indices where items[idx].status == .waiting {
            items[idx].status = .cancelled
            if let tmp = items[idx].tempURL {
                try? FileManager.default.removeItem(at: tmp)
                items[idx].tempURL = nil
            }
        }
        prepareTask?.cancel()
        prepareTask = nil
        bg.cancelAll()
        for idx in items.indices where items[idx].status == .preparing || items[idx].status == .uploading {
            let id = items[idx].id
            let tmp = items[idx].tempURL
            items[idx].status = .cancelled
            discardTemp(id: id, tempURL: tmp)
        }
        preparing = false
        cancelRequested = false
        scheduleAutoDismissIfNeeded()
    }

    /// Manual close of the floating card: drops finished items (including
    /// failures the user has seen) and their staged copies.
    func dismissFinished() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        clearFinished()
    }

    func clearFinished() {
        for item in items where !item.status.isActive {
            bg.removeRecord(itemID: item.id.uuidString)
            if let tmp = item.tempURL { try? FileManager.default.removeItem(at: tmp) }
        }
        items.removeAll { !$0.status.isActive }
    }

    /// All succeeded (or user-cancelled): show the done state briefly, then
    /// clear the queue so the floating card disappears. Failures block this.
    private func scheduleAutoDismissIfNeeded() {
        guard isAllSucceeded else { return }
        autoDismissTask?.cancel()
        autoDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, self.isAllSucceeded else { return }
            self.clearFinished()
        }
    }

    private func processNext() {
        guard !preparing, !cancelRequested else { return }
        guard !items.contains(where: { $0.status == .uploading || $0.status == .preparing }) else { return }
        guard let next = items.first(where: { $0.status == .waiting }) else { return }

        let client: APIClient
        if let lastClient {
            client = lastClient
        } else if let server = Keychain.get("server"), !server.isEmpty,
                  let token = Keychain.get("token"), !token.isEmpty {
            client = APIClient(server: server, token: token)
            lastClient = client
        } else {
            update(id: next.id) { $0.status = .failed("未配置服务器地址或令牌") }
            return
        }

        preparing = true
        let id = next.id
        update(id: id) { $0.status = .preparing; $0.progress = 0 }

        prepareTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.preparing = false
                self.prepareTask = nil
            }

            guard let item = self.items.first(where: { $0.id == id }) else { return }

            // Stage inside Application Support so iOS will not purge the file
            // from `tmp/` while the background URLSession reads it.
            let stagedURL: URL
            do {
                let source = item.tempURL ?? item.sourceURL
                let filename = item.filename
                stagedURL = try await Task.detached(priority: .userInitiated) {
                    try BackgroundUploader.shared.stageFileIfNeeded(from: source, filename: filename)
                }.value
                self.update(id: id) { $0.tempURL = stagedURL }
            } catch {
                if self.cancelRequested || error is CancellationError {
                    self.update(id: id) { $0.status = .cancelled }
                    self.discardTemp(id: id, tempURL: item.tempURL)
                } else {
                    self.update(id: id) { $0.status = .failed("读取文件失败：\(errorText(error))") }
                }
                self.processNext()
                self.scheduleAutoDismissIfNeeded()
                return
            }

            if self.cancelRequested || Task.isCancelled {
                self.update(id: id) { $0.status = .cancelled }
                self.discardTemp(id: id, tempURL: stagedURL)
                self.scheduleAutoDismissIfNeeded()
                return
            }

            do {
                let prepared = try await client.prepareUpload(
                    fileURL: stagedURL,
                    filename: item.filename,
                    remark: item.remark
                )
                if self.cancelRequested || Task.isCancelled {
                    if !prepared.fileID.isEmpty {
                        try? await client.deleteFile(id: prepared.fileID)
                    }
                    self.update(id: id) { $0.status = .cancelled }
                    self.discardTemp(id: id, tempURL: stagedURL)
                    self.scheduleAutoDismissIfNeeded()
                    return
                }
                self.update(id: id) { $0.status = .uploading; $0.progress = 0 }
                self.bg.startUpload(
                    itemID: id.uuidString,
                    fileID: prepared.fileID,
                    mode: prepared.mode,
                    filename: item.filename,
                    remark: item.remark,
                    size: item.size,
                    fileURL: stagedURL,
                    request: prepared.request,
                    serverBaseURL: client.baseURL
                )
            } catch {
                let cancelled = self.cancelRequested || error is CancellationError
                    || (error as? URLError)?.code == .cancelled
                if cancelled {
                    self.update(id: id) { $0.status = .cancelled }
                    self.discardTemp(id: id, tempURL: stagedURL)
                } else {
                    // Keep the staged file so retry does not need the picker again.
                    self.update(id: id) { $0.status = .failed(errorText(error)) }
                }
                self.processNext()
                self.scheduleAutoDismissIfNeeded()
            }
        }
    }

    /// Remove the staged copy for a finished/cancelled item. Failed items
    /// keep theirs so retry works without re-picking.
    private func discardTemp(id: UUID, tempURL: URL?) {
        bg.removeRecord(itemID: id.uuidString)
        if let tmp = tempURL { try? FileManager.default.removeItem(at: tmp) }
        update(id: id) { $0.tempURL = nil }
    }

    private func update(id: UUID, _ mutate: (inout UploadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[idx])
    }
}
