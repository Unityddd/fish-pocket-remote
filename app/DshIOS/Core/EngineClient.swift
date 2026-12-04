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
/// login page until the gate's password is exchanged for its cookie first.
///
/// Cookies are kept by the system's cookie storage rather than sent by hand: a
/// hand-built `Cookie` header is not reliably put on the wire, and the gate cookie
/// has to survive from the login POST to the token exchange right after it.
final class EngineClient: NSObject, @unchecked Sendable, URLSessionTaskDelegate {
    let origin: URL
    private(set) var session: URLSession!
    /// 带一次性令牌的启动地址；令牌只是“第一次进门”用的，之后靠 cookie。
    let launchURL: URL?
    /// The session cookie as it last read, for diagnostics.
    private(set) var cookieHeader: String?
    /// The entry gate's password, when the server asks for one before the launch URL.
    private let gatePassword: String?

    init(server: URL, token: String?, gatePassword: String? = nil) {
        self.origin = server
        self.gatePassword = gatePassword
        if let token, !token.isEmpty {
            var components = URLComponents(url: server, resolvingAgainstBaseURL: false)!
            components.path = "/"
            components.queryItems = [URLQueryItem(name: "token", value: token)]
            self.launchURL = components.url
        } else {
            self.launchURL = nil
        }
        super.init()
        configureSession()
    }

    /// 老入口：整条启动地址自己带 origin。
    convenience init(launchURL: URL, gatePassword: String? = nil) {
        var components = URLComponents(url: launchURL, resolvingAgainstBaseURL: false)!
        let token = components.queryItems?.first { $0.name == "token" }?.value
        components.path = ""
        components.query = nil
        self.init(server: components.url!, token: token, gatePassword: gatePassword)
    }

    private func configureSession() {
        let configuration = URLSessionConfiguration.default
        // The gate's cookie and the engine's own are both first-party here; let the
        // system store and replay them.
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpCookieStorage = .shared
        configuration.timeoutIntervalForRequest = 600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// Exchange the launch token for the session cookie: `GET /?token=` answers
    /// 303 with Set-Cookie, which is read here instead of following the redirect.
    func authenticate() async throws {
        if let gatePassword, !gatePassword.isEmpty {
            try await loginGate(gatePassword)
        }
        // 先看手里那张会话 cookie 还认不认：token 每次 `dsh web` 重启都会变，cookie 有 30 天。
        // 已经有能用的 cookie 就不必再拿 token 换，服务器重启过也不会把 App 关在门外。
        if storedSessionCookie() != nil, await sessionWorks() {
            return
        }
        guard let launchURL else {
            throw EngineError(
                code: "AUTH",
                message: String(localized: "这台设备还没有登录令牌。在设置里填一次服务器地址和 token，之后就不用再填了。"),
                detail: .null
            )
        }
        let (body, response) = try await session.data(for: URLRequest(url: launchURL))
        guard let http = response as? HTTPURLResponse else {
            throw EngineError(code: "AUTH", message: String(localized: "服务器没有响应"), detail: .null)
        }
        // The cookie is in the response, and the system has already stored it.
        if let setCookie = http.value(forHTTPHeaderField: "Set-Cookie"),
           let pair = setCookie.split(separator: ";").first {
            cookieHeader = String(pair).trimmingCharacters(in: .whitespaces)
        } else if let stored = storedSessionCookie() {
            cookieHeader = "\(stored.name)=\(stored.value)"
        } else {
            throw EngineError(code: "AUTH", message: explainTokenRefusal(http, body: body), detail: .null)
        }
    }

    /// 手里那张 cookie 还能不能进控制台：能拿到带 `id="root"` 的首页就算通。
    private func sessionWorks() async -> Bool {
        guard let (data, response) = try? await session.data(for: URLRequest(url: origin.appendingPathComponent("/"))),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
        return String(data: data.prefix(8192), encoding: .utf8)?.contains("id=\"root\"") == true
    }

    /// 门禁挡住了：服务器回的是那张登录页，说明门禁 cookie 没送到。
    private func explainTokenRefusal(_ http: HTTPURLResponse, body: Data) -> String {
        let text = String(data: body.prefix(2048), encoding: .utf8) ?? ""
        if http.statusCode == 200, text.contains("输入访问密码") {
            return String(localized: "门禁没有通过：服务器返回了登录页（HTTP 200）。请确认访问密码填对了。")
        }
        if http.statusCode == 401 {
            return String(localized: "登录令牌被拒绝（HTTP 401）。服务器重启过的话，token 会变，需要重新获取。")
        }
        return String(localized: "登录失败（HTTP \(http.statusCode)）")
    }

    /// The engine's own cookie, as the system stored it: named after host:port, prefixed `dsh-auth`.
    private func storedSessionCookie() -> HTTPCookie? {
        HTTPCookieStorage.shared.cookies(for: origin)?.first { $0.name.hasPrefix("dsh-auth") }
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
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw EngineError(code: "GATE", message: String(localized: "门禁没有响应"), detail: .null)
        }
        if http.statusCode == 401 || http.statusCode == 429 {
            let message = http.statusCode == 429
                ? String(localized: "密码试错太多次，请 5 分钟后再试")
                : String(localized: "访问密码不对")
            throw EngineError(code: "GATE", message: message, detail: .null)
        }
        // 系统会自己存；再手工补一次，防止它在重定向响应上不落盘。
        storeCookie(http, for: origin)
        guard HTTPCookieStorage.shared.cookies(for: origin)?.contains(where: { $0.name == "dshgate" }) == true else {
            throw EngineError(code: "GATE", message: String(localized: "门禁没有发出登录凭据（HTTP \(http.statusCode)）"), detail: .null)
        }
    }

    private func storeCookie(_ http: HTTPURLResponse, for url: URL) {
        // 整条头一起交给系统解析：Expires 里的逗号不能当分隔符切开。
        guard let header = http.value(forHTTPHeaderField: "Set-Cookie") else { return }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// A request to the engine; the session's cookie storage adds its cookie.
    func request(_ url: URL) -> URLRequest {
        URLRequest(url: url)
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