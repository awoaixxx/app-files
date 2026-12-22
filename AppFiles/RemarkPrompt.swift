import SwiftUI
import UIKit

/// Remark prompt shown after picking files, before anything uploads.
///
/// Presented imperatively with UIKit (UIHostingController) after the
/// document picker has fully dismissed — SwiftUI sheet/fileImporter
/// presentation dropped callbacks on the user's device twice (1.0/1.1),
/// so this stays on the UIKit path that proved reliable in 1.2.
/// `isModalInPresentation` forces an explicit 开始上传 / 取消 choice, so
/// the asCopy sandbox copies are always either queued or cleaned up.
@MainActor
enum RemarkPromptPresenter {
    private static var activeHost: UIViewController?

    static func present(urls: [URL],
                        onConfirm: @escaping ([(url: URL, remark: String)]) -> Void,
                        onCancel: @escaping () -> Void) {
        guard let presenter = topViewController() else {
            onCancel()
            return
        }
        let view = RemarkPromptView(urls: urls) { entries in
            dismiss { onConfirm(entries) }
        } onCancel: {
            dismiss { onCancel() }
        }
        let host = UIHostingController(rootView: view)
        host.isModalInPresentation = true
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        activeHost = host
        presenter.present(host, animated: true)
    }

    private static func dismiss(then action: @escaping () -> Void) {
        guard let host = activeHost else { action(); return }
        activeHost = nil
        host.dismiss(animated: true) { action() }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

struct RemarkPromptView: View {
    let urls: [URL]
    var onConfirm: ([(url: URL, remark: String)]) -> Void
    var onCancel: () -> Void

    @State private var remarks: [String]
    @FocusState private var focusedIndex: Int?

    init(urls: [URL],
         onConfirm: @escaping ([(url: URL, remark: String)]) -> Void,
         onCancel: @escaping () -> Void) {
        self.urls = urls
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _remarks = State(initialValue: Array(repeating: "", count: urls.count))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "doc")
                                    .foregroundStyle(Color.accentColor)
                                Text(url.lastPathComponent)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text(Fmt.size(fileSize(url)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            TextField("备注（可留空）", text: $remarks[index])
                                .textFieldStyle(.roundedBorder)
                                .focused($focusedIndex, equals: index)
                                .submitLabel(index + 1 < urls.count ? .next : .done)
                                .onSubmit {
                                    focusedIndex = index + 1 < urls.count ? index + 1 : nil
                                }
                        }
                        .padding(.vertical, 2)
                    }
                } footer: {
                    Text("备注只用于列表显示，不影响文件名和下载链接。留空也可以，之后能在文件详情里改。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(urls.count > 1 ? "上传 \(urls.count) 个文件" : "上传文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始上传") {
                        let entries = zip(urls, remarks).map {
                            (url: $0.0, remark: $0.1.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                        onConfirm(entries)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }
}
