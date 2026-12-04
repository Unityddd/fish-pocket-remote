import SwiftUI

/// 连接页：填一台已经在跑的 DSH。
///
/// 服务器地址是 `https://主机:端口`；如果服务器前面有密码门禁，密码填在第二栏；
/// 登录令牌只在第一次需要（可以在那台机器上跑 `dsh web` 时看到，或者从它的
/// 启动地址里复制 `?token=` 后面那一段）。连上一次之后靠 cookie，之后不用再填。
struct RemoteConnectView: View {
    @State private var server = ""
    @State private var password = ""
    @State private var token = ""
    @State private var busy = false
    @State private var error: String?
    @State private var showAdvanced = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com:3080", text: $server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .disabled(busy)
                } header: {
                    Text("服务器地址")
                } footer: {
                    Text("那台机器上跑 `dsh web` 时打印的地址，去掉 `?token=` 那一段，只留 `https://主机:端口`。")
                }

                Section {
                    SecureField("没有就留空", text: $password)
                        .disabled(busy)
                } header: {
                    Text("访问密码")
                } footer: {
                    Text("服务器前面有密码门禁时填这里，只存在这台设备的钥匙串里。")
                }

                Section {
                    Toggle("填写登录令牌", isOn: $showAdvanced.animation())
                    if showAdvanced {
                        TextField("登录令牌", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(busy)
                    }
                } header: {
                    Text("登录令牌（可选）")
                } footer: {
                    Text("只有这台设备第一次连的时候需要。已经连过就不用了——会话凭据会一直留着，服务器重启也不受影响。")
                }

                Section {
                    Button {
                        Task { await connect() }
                    } label: {
                        HStack {
                            Spacer()
                            if busy {
                                ProgressView()
                            } else {
                                Text("连接").fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(busy || server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let error {
                    Section {
                        Text(error).foregroundStyle(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle("连接 DSH")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @MainActor
    private func connect() async {
        error = nil
        guard let url = RemoteDSH.parseServer(server) else {
            error = String(localized: "地址不对，形如 https://主机:端口")
            return
        }
        // 地址里自带 token 也认，省得用户再填一遍。
        let pastedToken = RemoteDSH.tokenValue(token, from: server) ?? ""
        busy = true
        defer { busy = false }
        let client = EngineClient(server: url, token: pastedToken, gatePassword: password.trimmingCharacters(in: .whitespaces))
        do {
            try await client.authenticate()
            _ = try? await client.call("workspace/initializeDefault")
        } catch {
            self.error = error.localizedDescription
            return
        }
        RemoteDSH.shared.save(server: server, password: password.trimmingCharacters(in: .whitespaces), token: pastedToken)
        RemoteDSH.shared.setMode(.remote)
        NodeEngine.shared.startRemote()
    }
}