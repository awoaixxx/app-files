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
    let id = UUID()
    var filename: String
    var remark: String = ""
    var size: Int64
    var status: UploadStatus = .waiting
    var progress: Double = 0
    var sourceURL: URL
    var tempURL: URL?
}

/// Serial upload queue shown as a floating card. Picked files first go
/// through the remark prompt, then into the queue; each item shows its own
/// progress / failure reason and can be retried. When everything succeeds
/// the card shows a done state for ~2 seconds and dismisses itself; if any
/// item failed it stays until retried successfully or closed manually, so
/// errors are never lost. The picker uses `asCopy: true`, so sources are
/// sandbox copies we own: used directly as the upload file (no second
/// copy), kept for retry after a failure, deleted once done / cancelled /
/// cleared.
@MainActor
final class UploadManager: ObservableObject {
    @Published var items: [UploadItem] = []
    var onFileUploaded: (() -> Void)?

    private var processing = false
    private var currentTask: Task<Void, Never>?
    private var autoDismissTask: Task<Void, Never>?
    private var cancelRequested = false
    private var lastClient: APIClient?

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
            // asCopy copies live inside our sandbox: upload them in place
            // instead of copying again. They are cleaned up when the item
            // finishes, is cancelled, or is cleared; failure keeps them
            // around so retry needs no re-pick.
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
        process()
        scheduleAutoDismissIfNeeded()
    }

    func retry(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        autoDismissTask?.cancel()
        autoDismissTask = nil
        items[idx].status = .waiting
        items[idx].progress = 0
        process()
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
        currentTask?.cancel()
        scheduleAutoDismissIfNeeded()
    }

    /// Manual close of the floating card: drops finished items (including
    /// failures the user has seen) and their sandbox copies.
    func dismissFinished() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        clearFinished()
    }

    func clearFinished() {
        for item in items where !item.status.isActive {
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

    private func process() {
        guard !processing, let client = lastClient else { return }
        processing = true
        cancelRequested = false
        currentTask = Task { [weak self] in
            guard let self else { return }
            while !self.cancelRequested,
                  let next = self.items.first(where: { $0.status == .waiting }) {
                await self.uploadOne(id: next.id, client: client)
            }
            self.processing = false
            self.cancelRequested = false
            self.currentTask = nil
            self.scheduleAutoDismissIfNeeded()
        }
    }

    /// Remove the sandbox copy for a finished/cancelled item. Failed items
    /// keep theirs so retry works without re-picking.
    private func discardTemp(id: UUID, tempURL: URL?) {
        if let tmp = tempURL { try? FileManager.default.removeItem(at: tmp) }
        update(id: id) { $0.tempURL = nil }
    }

    private func update(id: UUID, _ mutate: (inout UploadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        mutate(&items[idx])
    }

    private func uploadOne(id: UUID, client: APIClient) async {
        guard let item = items.first(where: { $0.id == id }) else { return }
        update(id: id) { $0.status = .preparing; $0.progress = 0 }

        // Copy out of the security scope first (streaming upload then reads a
        // plain temp file). Reuse the temp copy on retry.
        var tempURL = item.tempURL
        if tempURL == nil || !FileManager.default.fileExists(atPath: tempURL!.path) {
            let source = item.sourceURL
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("upload-\(UUID().uuidString)-\(item.filename)")
            do {
                try await Task.detached(priority: .userInitiated) {
                    let scoped = source.startAccessingSecurityScopedResource()
                    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                    try FileManager.default.copyItem(at: source, to: tmp)
                }.value
                tempURL = tmp
                update(id: id) { $0.tempURL = tmp }
            } catch {
                if cancelRequested || error is CancellationError {
                    update(id: id) { $0.status = .cancelled }
                    discardTemp(id: id, tempURL: tempURL)
                } else {
                    update(id: id) { $0.status = .failed("读取文件失败：\(errorText(error))") }
                }
                return
            }
        }
        guard let fileURL = tempURL else {
            update(id: id) { $0.status = .failed("读取文件失败：临时文件不存在") }
            return
        }
        if cancelRequested {
            update(id: id) { $0.status = .cancelled }
            discardTemp(id: id, tempURL: tempURL)
            return
        }

        update(id: id) { $0.status = .uploading; $0.progress = 0 }
        do {
            try await client.upload(fileURL: fileURL, filename: item.filename, remark: item.remark) { [weak self] fraction in
                Task { @MainActor [weak self] in
                    guard let self,
                          let cur = self.items.first(where: { $0.id == id }),
                          cur.status == .uploading,
                          abs(cur.progress - fraction) >= 0.005 || fraction >= 1 else { return }
                    self.update(id: id) { $0.progress = fraction }
                }
            }
            update(id: id) { $0.status = .done; $0.progress = 1 }
            if let tmp = tempURL { try? FileManager.default.removeItem(at: tmp) }
            update(id: id) { $0.tempURL = nil }
            onFileUploaded?()
        } catch {
            let cancelled = cancelRequested || error is CancellationError
                || (error as? URLError)?.code == .cancelled
            if cancelled {
                update(id: id) { $0.status = .cancelled }
                discardTemp(id: id, tempURL: tempURL)
            } else {
                // Keep the temp copy so retry does not need the picker again.
                update(id: id) { $0.status = .failed(errorText(error)) }
            }
        }
    }
}
