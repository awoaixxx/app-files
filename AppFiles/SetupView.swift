import SwiftUI

struct SetupView: View {
    @EnvironmentObject var state: AppState
    @State private var server = ""
    @State private var token = ""
    @State private var testing = false
    @State private var message: String?
    @State private var messageOK = false

    private var canSubmit: Bool {
        !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "folder.badge.gearshape")
                            .font(.system(size: 44))
                            .foregroundStyle(.tint)
                        Text("文件分发")
                            .font(.title2.bold())
                        Text("填写服务器地址和管理员令牌后开始使用")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .listRowBackground(Color.clear)
                }

                Section("服务器") {
                    TextField("服务器地址（如 https://example.com）", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("管理员令牌", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                if let message {
                    Section {
                        Label(message, systemImage: messageOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(messageOK ? .green : .red)
                            .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        Task { await testOnly() }
                    } label: {
                        HStack {
                            Text("测试连接")
                            if testing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(testing || !canSubmit)

                    Button {
                        Task { await saveAndEnter() }
                    } label: {
                        Text("保存并进入").bold()
                    }
                    .disabled(testing || !canSubmit)
                } footer: {
                    Text("令牌只保存在本机钥匙串中。")
                }
            }
            .navigationTitle("设置")
            .onAppear {
                server = state.server
                if !state.token.isEmpty { token = state.token }
            }
        }
    }

    @MainActor
    private func testOnly() async {
        testing = true
        defer { testing = false }
        do {
            let ok = try await APIClient(server: server, token: token).ping()
            messageOK = ok
            message = ok ? "连接成功" : "服务器返回异常"
        } catch {
            messageOK = false
            message = errorText(error)
        }
    }

    @MainActor
    private func saveAndEnter() async {
        testing = true
        defer { testing = false }
        do {
            let ok = try await APIClient(server: server, token: token).ping()
            guard ok else {
                messageOK = false
                message = "服务器返回异常，未保存"
                return
            }
            state.save(server: server, token: token)
        } catch {
            messageOK = false
            message = errorText(error)
        }
    }
}
