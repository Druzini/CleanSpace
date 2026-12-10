import AppKit
import CryptoKit
import Foundation
import Network

/// One Google sign-in for every Google widget (Gmail, Tasks, Drive).
///
/// OAuth 2.0 for installed apps: the browser opens Google's consent page,
/// Google redirects to a one-shot server on 127.0.0.1, and the code is traded
/// for tokens with PKCE. The refresh token lives in the Keychain; access tokens
/// only in memory.
@MainActor
final class GoogleAccount: ObservableObject {
    static let shared = GoogleAccount()

    enum Status: Equatable {
        case notConfigured
        case signedOut
        case signingIn
        case signedIn(email: String)
        case failed(String)
    }

    @Published private(set) var status: Status = .signedOut

    static let scopes = [
        "openid", "email",
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/tasks",
        "https://www.googleapis.com/auth/drive.metadata.readonly",
        // Not Keep: Google refuses its scope on consent screens ("cannot be shown");
        // the Keep API is only for Workspace admins through domain-wide delegation.
    ]

    /// The OAuth client from Google Cloud (type "Desktop app"). Google says a
    /// desktop client's secret is not confidential; it's still kept off disk in plain files.
    /// A client typed in Settings wins; otherwise the one bundled at build time.
    var clientID: String {
        get {
            let custom = UserDefaults.standard.string(forKey: "google.clientID") ?? ""
            return custom.isEmpty ? (Self.bundled?.id ?? "") : custom
        }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "google.clientID"); refreshStatus() }
    }

    var clientSecret: String {
        get {
            if UserDefaults.standard.string(forKey: "google.clientID")?.isEmpty == false {
                return Keychain.get("clientSecret") ?? ""
            }
            return Self.bundled?.secret ?? Keychain.get("clientSecret") ?? ""
        }
        set {
            let v = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.isEmpty { Keychain.delete("clientSecret") } else { Keychain.set(v, for: "clientSecret") }
            refreshStatus()
        }
    }

    /// Config/google-client.json, copied into the app by scripts/build-app.sh.
    static let bundled: (id: String, secret: String)? = {
        guard let url = Bundle.main.url(forResource: "google-client", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? client(fromJSON: data)
    }()

    var isSignedIn: Bool { if case .signedIn = status { true } else { false } }

    private var accessToken: String?
    private var refreshToken: String?
    private var accessExpiry = Date.distantPast
    private var server: LoopbackServer?

    private init() { refreshStatus() }

    private func refreshStatus() {
        if clientID.isEmpty { status = .notConfigured; return }
        // Never touch the Keychain here: it runs at launch on the main thread, and a
        // Keychain prompt would freeze the whole desktop until it's answered.
        if UserDefaults.standard.string(forKey: "google.email") != nil {
            status = .signedIn(email: UserDefaults.standard.string(forKey: "google.email") ?? "Google account")
        } else if status != .signingIn {
            status = .signedOut
        }
    }

    // MARK: Sign in / out

    func signIn() {
        guard !clientID.isEmpty else { status = .notConfigured; return }
        status = .signingIn
        let verifier = Self.randomURLSafe(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.randomURLSafe(24)

        let server = LoopbackServer()
        self.server = server
        server.start { [weak self] port in
            guard let self else { return }
            let redirect = "http://127.0.0.1:\(port)"
            var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            c.queryItems = [
                .init(name: "client_id", value: self.clientID),
                .init(name: "redirect_uri", value: redirect),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: Self.scopes.joined(separator: " ")),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "state", value: state),
                .init(name: "access_type", value: "offline"),
                .init(name: "prompt", value: "consent"),
            ]
            Self.openInChrome(c.url!)
            server.onRequest = { [weak self] query in
                Task { @MainActor in
                    guard let self else { return }
                    self.server?.stop(); self.server = nil
                    if query["state"] != state { self.status = .failed("Sign-in was interrupted. Try again."); return }
                    guard let code = query["code"] else {
                        self.status = .failed(query["error"] == "access_denied" ? "Access was not allowed." : "Google didn't send a code.")
                        return
                    }
                    await self.exchange(code: code, verifier: verifier, redirect: redirect)
                }
            }
        }
    }

    /// Google's sign-in page in Chrome, where the user is already signed in
    /// to Google; the default browser when Chrome isn't installed.
    private static func openInChrome(_ url: URL) {
        let ws = NSWorkspace.shared
        guard let chrome = ws.urlForApplication(withBundleIdentifier: "com.google.Chrome") else { ws.open(url); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        ws.open([url], withApplicationAt: chrome, configuration: config) { _, error in
            if error != nil { DispatchQueue.main.async { NSWorkspace.shared.open(url) } }
        }
    }

    func signOut() {
        if let token = Keychain.get("refreshToken") {
            // Best effort: tell Google to forget the grant.
            var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = "token=\(Self.formEncode(token))".data(using: .utf8)
            URLSession.shared.dataTask(with: r).resume()
        }
        Keychain.delete("refreshToken")
        refreshToken = nil
        UserDefaults.standard.removeObject(forKey: "google.email")
        UserDefaults.standard.removeObject(forKey: "google.scopes")
        accessToken = nil
        refreshStatus()
    }

    private func exchange(code: String, verifier: String, redirect: String) async {
        do {
            let token = try await tokenRequest([
                "code": code, "code_verifier": verifier, "redirect_uri": redirect, "grant_type": "authorization_code",
            ])
            guard let refresh = token.refresh_token else { throw GoogleError.message("Google didn't return a refresh token.") }
            Keychain.set(refresh, for: "refreshToken")
            refreshToken = refresh
            remember(scopes: token.scope)
            accessToken = token.access_token
            accessExpiry = Date().addingTimeInterval(TimeInterval(token.expires_in ?? 3000) - 60)
            let email = Self.email(fromIDToken: token.id_token) ?? "Google account"
            UserDefaults.standard.set(email, forKey: "google.email")
            status = .signedIn(email: email)
            Log.app.notice("google: signed in")
            NotificationCenter.default.post(name: .googleAccountChanged, object: nil)
            MailMonitor.shared.refresh()
        } catch {
            if case GoogleError.http(let c, let body) = error {
                Log.app.error("google token \(c): \(body.prefix(300), privacy: .public)")
            }
            status = .failed(error.localizedDescription)
        }
    }

    /// The ID and secret from the client JSON Google Cloud Console downloads
    /// (`{"installed": {...}}` for desktop clients, `{"web": {...}}` otherwise).
    nonisolated static func client(fromJSON data: Data) throws -> (id: String, secret: String) {
        struct File: Decodable {
            struct Client: Decodable { var client_id: String; var client_secret: String? }
            var installed: Client?
            var web: Client?
        }
        guard let file = try? JSONDecoder().decode(File.self, from: data), let c = file.installed ?? file.web,
              !c.client_id.isEmpty else {
            throw GoogleError.message("That isn't a Google OAuth client file.")
        }
        guard let secret = c.client_secret, !secret.isEmpty else {
            throw GoogleError.message("The file has no client secret.")
        }
        return (c.client_id, secret)
    }

    /// What the user allowed, as Google last reported it (nil until a token arrives).
    var grantedScopes: Set<String>? {
        UserDefaults.standard.string(forKey: "google.scopes").map { Set($0.split(separator: " ").map(String.init)) }
    }

    /// False only when Google said the scope wasn't granted.
    func allows(_ scope: String) -> Bool { grantedScopes?.contains(scope) ?? true }

    private func remember(scopes: String?) {
        guard let scopes else { return }
        UserDefaults.standard.set(scopes, forKey: "google.scopes")
        objectWillChange.send()
    }

    /// A valid access token, refreshed when it's about to expire.
    func token() async throws -> String {
        if let accessToken, accessExpiry > Date() { return accessToken }
        // Read once, off the main thread (macOS may ask the user first).
        if refreshToken == nil {
            refreshToken = await Task.detached(priority: .userInitiated) { Keychain.get("refreshToken") }.value
        }
        guard let refresh = refreshToken else {
            UserDefaults.standard.removeObject(forKey: "google.email")
            refreshStatus()
            throw GoogleError.signedOut
        }
        do {
            let t = try await tokenRequest(["refresh_token": refresh, "grant_type": "refresh_token"])
            remember(scopes: t.scope)
            accessToken = t.access_token
            accessExpiry = Date().addingTimeInterval(TimeInterval(t.expires_in ?? 3000) - 60)
            return t.access_token
        } catch GoogleError.http(400, _) {
            // The grant was revoked or expired: back to signed out.
            Keychain.delete("refreshToken")
            refreshToken = nil
            UserDefaults.standard.removeObject(forKey: "google.email")
            refreshStatus()
            throw GoogleError.signedOut
        }
    }

    private struct TokenResponse: Decodable {
        var access_token: String
        var expires_in: Int?
        var refresh_token: String?
        var id_token: String?
        var scope: String?
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> TokenResponse {
        var all = fields
        all["client_id"] = clientID
        if !clientSecret.isEmpty { all["client_secret"] = clientSecret }
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = all.map { "\($0.key)=\(Self.formEncode($0.value))" }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw GoogleError.http(code, String(data: data, encoding: .utf8) ?? "") }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: Helpers (pure)

    nonisolated static func randomURLSafe(_ bytes: Int) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return data.base64URL
    }

    nonisolated static func formEncode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? s
    }

    /// The email claim from an ID token's payload (no signature check needed:
    /// it came straight from Google's token endpoint over TLS).
    nonisolated static func email(fromIDToken token: String?) -> String? {
        guard let parts = token?.split(separator: "."), parts.count >= 2 else { return nil }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["email"] as? String
    }

    /// "GET /?code=4/abc&state=xyz HTTP/1.1" → ["code": "4/abc", "state": "xyz"].
    nonisolated static func query(fromRequestLine line: String) -> [String: String] {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let c = URLComponents(string: "http://127.0.0.1" + parts[1]) else { return [:] }
        var out: [String: String] = [:]
        for item in c.queryItems ?? [] { out[item.name] = item.value ?? "" }
        return out
    }
}

enum GoogleError: LocalizedError {
    case signedOut
    case http(Int, String)
    case message(String)

    var errorDescription: String? {
        switch self {
        case .signedOut: "Not signed in to Google."
        case .http(let code, _): "Google answered with error \(code)."
        case .message(let m): m
        }
    }
}

extension Notification.Name {
    static let googleAccountChanged = Notification.Name("app.cleanspace.googleAccountChanged")
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// A one-request HTTP server on 127.0.0.1 that catches Google's redirect.
final class LoopbackServer: @unchecked Sendable {
    private var listener: NWListener?
    var onRequest: (([String: String]) -> Void)?

    func start(ready: @escaping @MainActor (UInt16) -> Void) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: params) else { return }
        self.listener = listener
        listener.stateUpdateHandler = { state in
            if case .ready = state, let port = listener.port?.rawValue {
                DispatchQueue.main.async { MainActor.assumeIsolated { ready(port) } }
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let line = text.components(separatedBy: "\r\n").first ?? ""
                let query = GoogleAccount.query(fromRequestLine: line)
                // The browser also asks for /favicon.ico; only the redirect carries a code or error.
                let isRedirect = query["code"] != nil || query["error"] != nil
                let body = isRedirect
                    ? "<html><body style='font:16px -apple-system;text-align:center;padding-top:80px'><h2>CleanSpace is connected</h2><p>You can close this tab.</p></body></html>"
                    : ""
                let response = "HTTP/1.1 \(isRedirect ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                conn.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                if isRedirect { self?.onRequest?(query) }
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }
}
