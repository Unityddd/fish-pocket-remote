import SwiftUI

/// 第一次启动时显示：填一台已经在跑的 DSH，本机引擎不会启动。
///
/// 地址是那台机器上 `dsh web` 打印出来的启动地址（带 `?token=`）；如果服务器
/// 前面有密码门禁，密码就是那个门的密码，没有就留空。
struct RemoteConnectView: View {
    @State private var address = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com:3080/?token=…", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .disabled(busy)
                } header: {
                    Text("服务器地址")
                } footer: {
                    Text("在那台机器上运行 `dsh web` 时会打印一行带 token 的地址，整行贴进来。token 每次重启都会变，但连上一次之后靠 cookie 保持登录。")
                }

                Section {
                    SecureField("没有就留空", text: $password)
                        .disabled(busy)
                } header: {
                    Text("访问密码")
                } footer: {
                    Text("服务器前面有密码门禁时填这里，只在这台设备上保存。")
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
                    .disabled(busy || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let error {
                    Section {
                        Text(error)
                            .foregroundStyle(.red)
                            .font(.footnote)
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
        guard let url = launchURL(from: address) else {
            error = String(localized: "地址不对，要整条贴进来，形如 https://主机:端口/?token=…")
            return
        }
        busy = true
        defer { busy = false }
        let client = EngineClient(launchURL: url, gatePassword: password.trimmingCharacters(in: .whitespaces))
        do {
            try await client.authenticate()
            // 认证通过就说明门禁和 token 都被接受了；再读一条只读接口确认这台引擎真的在跑。
            _ = try? await client.call("workspace/initializeDefault")
        } catch {
            self.error = error.localizedDescription
            return
        }
        RemoteDSH.shared.save(launchURL: url, password: password.trimmingCharacters(in: .whitespaces))
        NodeEngine.shared.startRemote()
    }

    /// 粘进来的地址：补上协议，必须带 token。
    private func launchURL(from raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              url.host != nil,
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.query?.contains("token=") == true
        else { return nil }
        return url
    }
}
