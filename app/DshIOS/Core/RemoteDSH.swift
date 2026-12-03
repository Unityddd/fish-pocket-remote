import Combine
import Foundation
import Security

/// Remote mode: instead of starting the DSH engine inside the app, connect to a
/// DSH that is already running on a server.
///
/// The address is the launch URL `dsh web` prints (`https://host:port/?token=…`).
/// The password is the one the server's entry gate asks for before that URL is
/// accepted; leave it empty for a server without a gate.
///
/// Only one mode runs at a time: a configured address means the local engine is
/// never started (`NodeEngine.start`).
@MainActor
final class RemoteDSH: ObservableObject {
    static let shared = RemoteDSH()

    private enum Key {
        static let launchURL = "remoteDSH.launchURL"
        static let password = "remoteDSH.password"
    }

    /// Whether an address is configured, so the app skips the local engine and
    /// goes straight to the connect screen's successor.
    @Published private(set) var configured = false

    private(set) var launchURL: URL?
    private(set) var password: String?

    private init() {
        reload()
    }

    func reload() {
        launchURL = UserDefaults.standard.string(forKey: Key.launchURL).flatMap(URL.init(string:))
        password = KeychainStore.string(for: Key.password)
        configured = launchURL != nil
    }

    func save(launchURL: URL, password: String) {
        UserDefaults.standard.set(launchURL.absoluteString, forKey: Key.launchURL)
        KeychainStore.set(password.isEmpty ? nil : password, for: Key.password)
        reload()
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: Key.launchURL)
        KeychainStore.set(nil, for: Key.password)
        reload()
    }

    /// The client this mode talks through; `nil` until an address is saved.
    func makeClient() -> EngineClient? {
        guard let launchURL else { return nil }
        return EngineClient(launchURL: launchURL, gatePassword: password)
    }
}

/// The password at rest. A launch URL is not a secret on its own (it is spent on
/// first use), but the gate password is reused for every later connection.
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
