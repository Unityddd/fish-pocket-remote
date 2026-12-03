import Foundation

/// Failure reported by the engine for one RPC, or by the transport.
struct EngineError: LocalizedError, Sendable {
    let code: String?
    let message: String
    let detail: JSON

    var errorDescription: String? { message }
}

/// The engine's HTTP API, spoken the way its web frontend speaks it: the
/// launch URL's token is exchanged for a session cookie, then every call is
/// `POST /api/<method>` with a `client-request` envelope.
///
/// A server behind an entry gate (`gatePassword`) answers the launch URL with a
/// login page until the gate's password is exchanged for its cookie first; the
/// two cookies are then sent together.
final class EngineClient: NSObject, @unchecked Sendable, URLSessionTaskDelegate {
    let origin: URL
    private(set) var session: URLSession!
    let launchURL: URL
    /// The session cookie, sent explicitly (it is named after host:port and set on a 303).
    private(set) var cookieHeader: String?
    /// The entry gate's password, when the server asks for one before the launch URL.
    private let gatePassword: String?
    /// The entry gate's cookie, sent alongside the session cookie.
    private(set) var gateCookie: String?

    init(launchURL: URL, gatePassword: String? = nil) {
        self.launchURL = launchURL
        self.gatePassword = gatePassword
        var components = URLComponents(url: launchURL, resolvingAgainstBaseURL: false)!
        components.path = ""
        components.query = nil
        origin = components.url!
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Everything the server needs to know this browser: the gate's cookie and
    /// the engine's session cookie. Either may be absent.
    private var cookiePair: String? {
        let parts = [gateCookie, cookieHeader].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    /// Exchange the launch token for the session cookie: `GET /?token=` answers
    /// 303 with Set-Cookie, which is read here instead of following the redirect.
    func authenticate() async throws {
        if let gatePassword, !gatePassword.isEmpty {
            try await loginGate(gatePassword)
        }
        var request = URLRequest(url: launchURL)
        if let cookiePair { request.setValue(cookiePair, forHTTPHeaderField: "Cookie") }
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
              let pair = setCookie.split(separator: ";").first else {
            throw EngineError(code: "AUTH", message: String(localized: "引擎拒绝了登录令牌"), detail: .null)
        }
        cookieHeader = String(pair).trimmingCharacters(in: .whitespaces)
    }

    /// Exchange the entry gate's password for its cookie (`POST /_login`).
    private func loginGate(_ password: String) async throws {
        var request = URLRequest(url: origin.appendingPathComponent("_login"))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
        var fields = URLComponents()
        fields.queryItems = [
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "next", value: "/"),
        ]
        request.httpBody = fields.percentEncodedQuery?.data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EngineError(code: "GATE", message: String(localized: "门禁没有响应"), detail: .null)
        }
        if http.statusCode == 401 || http.statusCode == 429 {
            let message = http.statusCode == 429
                ? String(localized: "密码试错太多次，请稍后再试")
                : String(localized: "密码不对")
            throw EngineError(code: "GATE", message: message, detail: .null)
        }
        guard let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
              let pair = setCookie.split(separator: ";").first else {
            throw EngineError(code: "GATE", message: String(localized: "门禁没有发出登录凭据"), detail: .null)
        }
        gateCookie = String(pair).trimmingCharacters(in: .whitespaces)
        _ = data
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// A request to the engine carrying the session cookie.
    func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if let cookiePair { request.setValue(cookiePair, forHTTPHeaderField: "Cookie") }
        return request
    }

    /// One RPC call; returns `result.value`, throws `result.error`.
    @discardableResult
    func call(_ method: String, _ args: JSON = [:]) async throws -> JSON {
        var request = self.request(origin.appendingPathComponent("api/\(method)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let envelope: JSON = [
            "type": "client-request",
            "rpcId": .string(UUID().uuidString.lowercased()),
            "method": .string(method),
            "payload": ["args": args],
        ]
        request.httpBody = try JSONEncoder().encode(envelope)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let reply = try? JSON.parse(data) else {
            throw EngineError(code: "HTTP_\(status)", message: String(localized: "\(method) 返回了无法解析的响应（HTTP \(status)）"), detail: .null)
        }
        let result = reply["result"]
        if result["ok"].bool == true { return result["value"] }
        let error = result["error"].isNull ? reply["error"] : result["error"]
        throw EngineError(
            code: error["code"].string,
            message: error["message"].string ?? String(localized: "\(method) 调用失败"),
            detail: error
        )
    }
}
