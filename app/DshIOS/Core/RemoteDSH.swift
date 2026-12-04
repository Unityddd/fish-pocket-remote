import Combine
import Foundation
import Security

/// 运行方式：引擎跑在手机里，还是连一台服务器上的 DSH。
enum RunMode: String, CaseIterable, Identifiable {
    case remote
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .remote: String(localized: "远程服务器")
        case .local: String(localized: "本机引擎")
        }
    }

    var detail: String {
        switch self {
        case .remote: String(localized: "连一台已经跑着的 DSH，算力和文件都在那台机器上")
        case .local: String(localized: "引擎跑在手机里，能用日历、健康、照片这些本机能力")
        }
    }
}

/// 远程模式的连接信息，以及当前的运行方式。
///
/// 只存服务器地址、门禁密码和一次性的登录令牌。令牌用过一次就不需要了（会话 cookie
/// 会留在系统 cookie 存储里），所以它只是“第一次进门”的凭据。
@MainActor
final class RemoteDSH: ObservableObject {
    static let shared = RemoteDSH()

    private enum Key {
        static let mode = "runMode"
        static let server = "remoteDSH.server"
        static let token = "remoteDSH.token"
        static let password = "remoteDSH.password"
    }

    /// 远程模式配好过一次，就说明这台设备想连服务器。
    @Published private(set) var mode: RunMode = .local
    @Published private(set) var server: URL?
    @Published private(set) var hasToken = false

    private(set) var token: String?
    private(set) var password: String?

    private init() {
        reload()
    }

    func reload() {
        server = UserDefaults.standard.string(forKey: Key.server).flatMap(Self.parseServer)
        token = UserDefaults.standard.string(forKey: Key.token)
        hasToken = token?.isEmpty == false
        password = KeychainStore.string(for: Key.password)
        if let raw = UserDefaults.standard.string(forKey: Key.mode), let stored = RunMode(rawValue: raw) {
            mode = stored
        } else {
            // 没选过：配过服务器就当远程，否则本机。
            mode = server == nil ? .local : .remote
        }
    }

    func setMode(_ mode: RunMode) {
        self.mode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Key.mode)
    }

    /// 保存远程连接。地址可以是 `https://host:port`，也可以是带 `?token=` 的整条启动地址。
    func save(server raw: String, password: String, token rawToken: String) {
        let parsed = Self.parseServer(raw)
        UserDefaults.standard.set(parsed?.absoluteString ?? raw.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.server)
        let token = Self.tokenValue(rawToken, from: raw)
        if let token, !token.isEmpty {
            UserDefaults.standard.set(token, forKey: Key.token)
        }
        KeychainStore.set(password.isEmpty ? nil : password, for: Key.password)
        reload()
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: Key.server)
        UserDefaults.standard.removeObject(forKey: Key.token)
        KeychainStore.set(nil, for: Key.password)
        reload()
    }

    /// 这台设备现在要连的服务器；本机模式下是 nil。
    var activeServer: URL? { mode == .remote ? server : nil }

    func makeClient() -> EngineClient? {
        guard let server else { return nil }
        return EngineClient(server: server, token: token, gatePassword: password)
    }

    // MARK: - 解析

    /// 接受 `https://host:port`、`https://host:port/`、带 `?token=…` 的整条地址。
    static func parseServer(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              components.host != nil else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// 地址里带了 token，或者单独填了 token，取一个。
    static func tokenValue(_ rawToken: String, from raw: String) -> String? {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        guard let components = URLComponents(string: raw.contains("://") ? raw : "https://" + raw) else { return nil }
        return components.queryItems?.first { $0.name == "token" }?.value
    }
}

/// 密码放在 Keychain 里，不跟着 UserDefaults 一起被备份出去。
enum KeychainStore {
    private static let service = "fish-pocket-remote"

    static func set(_ value: String?, for account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func string(for account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}