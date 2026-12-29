import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A way to sign in that the server offers.
public struct MaAuthProvider: Codable, Equatable, Identifiable, Sendable {
    public let providerId: String
    public let providerType: String
    public let requiresRedirect: Bool
    public let name: String?

    public var id: String { providerId }
    public var isHomeAssistant: Bool { providerType == "homeassistant" }
    public var displayName: String { isHomeAssistant ? "Home Assistant" : (name ?? providerId.capitalized) }

    enum CodingKeys: String, CodingKey {
        case providerId = "provider_id"
        case providerType = "provider_type"
        case requiresRedirect = "requires_redirect"
        case name
    }
}

/// A sign-in the user is completing in the browser.
public struct BrowserSignIn: Equatable, Sendable {
    public let authorizationURL: URL
    let state: String?
    let codeVerifier: String?
}

/// Signs a user in over an unauthenticated Music Assistant connection.
///
/// Browser sign-ins return to `musicassistant://auth/callback`, the only app address Music Assistant
/// servers accept. `ASWebAuthenticationSession` catches it inside the app, so GlassMA doesn't
/// register that scheme and never competes with the official app for it.
public actor SignInSession {
    public static let callbackScheme = "musicassistant"
    static let callbackURL = "musicassistant://auth/callback"
    /// From this API schema on, the callback carries a one-time code instead of the access token.
    static let codeExchangeSchema = 142

    private let serverURL: String
    private let wsFactory: any WebSocketFactory
    private let client: MusicAssistantClient
    private var info: MaServerInfo?

    public init(serverURL: String, wsFactory: any WebSocketFactory) {
        self.serverURL = MaURLHelper.normalizeHTTPURL(serverURL)
        self.wsFactory = wsFactory
        self.client = MusicAssistantClient(wsFactory: wsFactory)
    }

    public func close() async { await client.disconnect() }

    /// Connects if needed and returns what the server says about itself.
    @discardableResult
    public func serverInfo() async throws -> MaServerInfo {
        if let info { return info }
        let fresh = try await client.connectAnonymously(serverURL: serverURL)
        info = fresh
        return fresh
    }

    public func providers() async throws -> [MaAuthProvider] {
        let result = try await send("auth/providers")
        let data = try JSONSerialization.data(withJSONObject: result as? [Any] ?? [])
        return try JSONDecoder().decode([MaAuthProvider].self, from: data)
    }

    public func signIn(username: String, password: String, deviceName: String) async throws -> String {
        try accessToken(from: await send("auth/login", [
            "username": username, "password": password, "device_name": deviceName,
        ]))
    }

    public func beginBrowserSignIn(_ provider: MaAuthProvider) async throws -> BrowserSignIn {
        var args: [String: any Sendable] = ["provider_id": provider.providerId, "return_url": Self.callbackURL]
        var verifier: String?
        #if canImport(CryptoKit)
        if try await serverInfo().schemaVersion >= Self.codeExchangeSchema {
            let secret = SymmetricKey(size: .bits256).withUnsafeBytes { Self.base64URL(Data($0)) }
            args["code_challenge"] = Self.base64URL(Data(SHA256.hash(data: Data(secret.utf8))))
            args["code_challenge_method"] = "S256"
            verifier = secret
        }
        #endif
        let result = try await send("auth/authorization_url", args) as? [String: Any]
        guard let raw = result?["authorization_url"] as? String, let url = URL(string: raw) else {
            throw MusicAssistantError(result?["error"] as? String ?? "\(provider.displayName) sign-in isn't available")
        }
        return BrowserSignIn(authorizationURL: url, state: result?["state"] as? String, codeVerifier: verifier)
    }

    public func finishBrowserSignIn(_ pending: BrowserSignIn, callback: URL, deviceName: String) async throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard let code = value("code"), !code.isEmpty else {
            throw MusicAssistantError(value("error_description") ?? "Sign-in wasn't completed")
        }
        guard let verifier = pending.codeVerifier else { return code }
        guard let state = pending.state, value("state") == state else {
            throw MusicAssistantError("Sign-in response didn't match. Please try again.")
        }
        return try accessToken(from: await send("auth/exchange", [
            "state": state, "code": code, "code_verifier": verifier, "device_name": deviceName,
        ]))
    }

    /// Swaps a session token, which lapses when unused, for one that lasts a year.
    public func longLivedToken(from token: String, name: String) async throws -> String {
        let authenticated = MusicAssistantClient(wsFactory: wsFactory)
        do {
            _ = try await authenticated.connect(serverURL: serverURL, token: token)
            let created = try await authenticated.sendCommand("auth/token/create", args: ["name": name])
            await authenticated.disconnect()
            guard let longLived = created.value as? String, !longLived.isEmpty else { return token }
            return longLived
        } catch {
            await authenticated.disconnect()
            throw error
        }
    }

    private func send(_ command: String, _ args: [String: any Sendable] = [:]) async throws -> Any? {
        try await serverInfo()
        do {
            return try await client.sendCommand(command, args: args).value
        } catch let error as MusicAssistantError where error.errorCode != nil {
            throw error
        } catch {
            // The socket may have dropped while the user was in the browser.
            info = nil
            try await serverInfo()
            return try await client.sendCommand(command, args: args).value
        }
    }

    private func accessToken(from result: Any?) throws -> String {
        let dict = result as? [String: Any]
        guard let token = dict?["access_token"] as? String, !token.isEmpty else {
            throw MusicAssistantError(dict?["error"] as? String ?? "Sign-in failed")
        }
        return token
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
