import Foundation
import Testing
@testable import GlassMACore

/// Scripted Music Assistant server: hands out one mock socket per connection attempt.
private actor FakeServer {
    private(set) var connections: [MockWebSocketConnection] = []
    private(set) var commands: [(name: String, args: [String: Any])] = []
    private var refusals: Int
    private let schema: Int
    private let rejectAuth: Bool
    private let callbackResult: String

    init(schema: Int = 133, refusals: Int = 0, rejectAuth: Bool = false, authorization: String = "") {
        self.schema = schema
        self.refusals = refusals
        self.rejectAuth = rejectAuth
        self.callbackResult = authorization
    }

    nonisolated var factory: MockWebSocketFactory {
        MockWebSocketFactory { _ in await self.accept() }
    }

    func commandNames() -> [String] { commands.map(\.name) }
    func arg(_ command: String, _ key: String) -> String? {
        commands.last { $0.name == command }?.args[key] as? String
    }
    func refuseNext(_ count: Int) { refusals = count }
    func dropLatest() async { await connections.last?.close(reason: "software caused connection abort") }

    private func accept() async -> MockWebSocketConnection {
        let conn = MockWebSocketConnection { [weak self] msg, server in
            guard case .text(let text) = msg, let reply = await self?.reply(to: text) else { return }
            await server.pushFromServer(.text(reply))
        }
        connections.append(conn)
        if refusals > 0 {
            refusals -= 1
            await conn.close(reason: "refused")
        } else {
            await conn.pushFromServer(.text(#"{"server_id":"s","server_version":"2","schema_version":\#(schema),"name":"Home"}"#))
        }
        return conn
    }

    private func reply(to text: String) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let id = obj["message_id"] as? String, let name = obj["command"] as? String
        else { return nil }
        commands.append((name, obj["args"] as? [String: Any] ?? [:]))
        let result: String
        switch name {
        case "auth":
            if rejectAuth { return #"{"message_id":"\#(id)","error_code":20,"details":"Invalid token"}"# }
            result = #"{"authenticated":true}"#
        case "auth/providers":
            result = #"[{"provider_id":"builtin","provider_type":"builtin","requires_redirect":false},{"provider_id":"homeassistant","provider_type":"homeassistant","requires_redirect":true}]"#
        case "auth/authorization_url": result = callbackResult
        case "auth/exchange", "auth/login": result = #"{"success":true,"access_token":"session-token"}"#
        case "auth/token/create": result = #""long-token""#
        default: result = "[]"
        }
        return #"{"message_id":"\#(id)","result":\#(result)}"#
    }
}

private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return false
}

@Suite("Connection lifecycle")
struct ConnectionLifecycleTests {
    private let fast = ReconnectPolicy(baseDelay: 0.01, maxDelay: 0.02)

    private func isConnected(_ client: MusicAssistantClient) async -> Bool {
        if case .connected = await client.snapshot.connectionState { return true }
        return false
    }

    /// The dying receive loop of the first socket used to tear down the second one.
    @Test func connectingAgainKeepsTheNewConnection() async throws {
        let server = FakeServer()
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        for _ in 0..<5 {
            _ = try await client.connect(serverURL: "http://ma.local:8095", token: "t")
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(await isConnected(client))
        #expect(await server.connections.count == 5)
        await client.disconnect()
    }

    @Test func droppedSocketReconnectsAndReauthenticates() async throws {
        let server = FakeServer()
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        _ = try await client.connect(serverURL: "http://ma.local:8095", token: "t")
        await server.dropLatest()
        #expect(await eventually { await server.connections.count == 2 })
        #expect(await eventually { await isConnected(client) })
        #expect(await server.commandNames().filter { $0 == "auth" }.count == 2)
        await client.disconnect()
    }

    @Test func startKeepsTryingUntilTheServerIsReachable() async throws {
        let server = FakeServer(refusals: 3)
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        await client.start(serverURL: "http://ma.local:8095", token: "t")
        #expect(await eventually { await isConnected(client) })
        #expect(await server.connections.count == 4)
        await client.disconnect()
    }

    @Test func rejectedTokenStopsRetryingAndAsksForSignIn() async throws {
        let server = FakeServer(rejectAuth: true)
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        await client.start(serverURL: "http://ma.local:8095", token: "bad")
        #expect(await eventually {
            if case .error(_, authRequired: true) = await client.snapshot.connectionState { return true }
            return false
        })
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(await server.connections.count == 1)
    }

    @Test func disconnectStaysDisconnected() async throws {
        let server = FakeServer()
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        _ = try await client.connect(serverURL: "http://ma.local:8095", token: "t")
        await client.disconnect()
        try await Task.sleep(nanoseconds: 80_000_000)
        #expect(await client.snapshot.connectionState == .disconnected)
        #expect(await server.connections.count == 1)
    }

    @Test func commandSentWhileReconnectingWaitsForTheConnection() async throws {
        let server = FakeServer()
        let client = MusicAssistantClient(wsFactory: server.factory, reconnectPolicy: fast)
        _ = try await client.connect(serverURL: "http://ma.local:8095", token: "t")
        await server.refuseNext(4)
        await server.dropLatest()
        #expect(await eventually { await !isConnected(client) })
        try await client.pause(playerId: "p")
        #expect(await server.commandNames().contains("players/cmd/pause"))
        await client.disconnect()
    }

    @Test func lostConnectionErrorsReadAsPlainLanguage() {
        let abort = NSError(domain: NSPOSIXErrorDomain, code: 53)
        #expect(ConnectionErrorText.describe(abort) == "Connection lost")
    }
}

@Suite("Sign-in")
struct SignInTests {
    /// Server 2.11 and older: the callback carries the access token itself.
    @Test func homeAssistantSignInOnOlderServer() async throws {
        let server = FakeServer(schema: 133, authorization: #"{"authorization_url":"https://ha.example/auth/authorize"}"#)
        let session = SignInSession(serverURL: "ma.local:8095", wsFactory: server.factory)
        let providers = try await session.providers()
        let found = providers.first { $0.isHomeAssistant }
        let ha = try #require(found)
        #expect(ha.displayName == "Home Assistant")

        let pending = try await session.beginBrowserSignIn(ha)
        #expect(await server.arg("auth/authorization_url", "return_url") == "musicassistant://auth/callback")
        #expect(await server.arg("auth/authorization_url", "code_challenge") == nil)
        let token = try await session.finishBrowserSignIn(
            pending, callback: URL(string: "musicassistant://auth/callback?code=abc")!, deviceName: "Test")
        #expect(token == "abc")
        await session.close()
    }

    #if canImport(CryptoKit)
    /// Server schema 142+: one-time code plus PKCE verifier.
    @Test func homeAssistantSignInWithCodeExchange() async throws {
        let server = FakeServer(schema: 142, authorization: #"{"authorization_url":"https://ha.example/a","state":"st"}"#)
        let session = SignInSession(serverURL: "ma.local:8095", wsFactory: server.factory)
        let found = try await session.providers().first { $0.isHomeAssistant }
        let ha = try #require(found)
        let pending = try await session.beginBrowserSignIn(ha)
        #expect(await server.arg("auth/authorization_url", "code_challenge")?.count == 43)

        await #expect(throws: MusicAssistantError.self) {
            _ = try await session.finishBrowserSignIn(
                pending, callback: URL(string: "musicassistant://auth/callback?code=x&state=other")!, deviceName: "Test")
        }
        let token = try await session.finishBrowserSignIn(
            pending, callback: URL(string: "musicassistant://auth/callback?code=x&state=st")!, deviceName: "Test")
        #expect(token == "session-token")
        #expect((await server.arg("auth/exchange", "code_verifier")?.count ?? 0) >= 43)
        await session.close()
    }
    #endif

    @Test func refusedSignInReportsTheReason() async throws {
        let server = FakeServer(authorization: #"{"authorization_url":"https://ha.example/a"}"#)
        let session = SignInSession(serverURL: "ma.local:8095", wsFactory: server.factory)
        let found = try await session.providers().first { $0.isHomeAssistant }
        let ha = try #require(found)
        let pending = try await session.beginBrowserSignIn(ha)
        do {
            _ = try await session.finishBrowserSignIn(
                pending,
                callback: URL(string: "musicassistant://auth/callback?error=idp_refused&error_description=Not%20allowed")!,
                deviceName: "Test")
            Issue.record("expected a failure")
        } catch {
            #expect(error.localizedDescription == "Not allowed")
        }
        await session.close()
    }

    @Test func passwordSignInReturnsToken() async throws {
        let server = FakeServer()
        let session = SignInSession(serverURL: "ma.local:8095", wsFactory: server.factory)
        #expect(try await session.signIn(username: "u", password: "p", deviceName: "Test") == "session-token")
        #expect(try await session.longLivedToken(from: "session-token", name: "Test") == "long-token")
        await session.close()
    }
}

@Suite("Sendspin endpoints")
struct SendspinEndpointTests {
    @Test func automaticEndpointsPreferTheAuthenticatedProxy() {
        let endpoints = SendspinEndpoint.automatic(serverURL: "http://ma.local:8095", token: "t")
        #expect(endpoints.map(\.url) == ["ws://ma.local:8095/sendspin", "ws://ma.local:8927/sendspin"])
        #expect(endpoints.map(\.authToken) == ["t", nil])
    }

    @Test func httpsServersNeverFallBackToAnUnencryptedPort() {
        let endpoints = SendspinEndpoint.automatic(serverURL: "https://ma.example.com/", token: "t")
        #expect(endpoints.map(\.url) == ["wss://ma.example.com/sendspin"])
    }

    @Test func fallsBackToTheDirectPortWhenTheProxyFails() async throws {
        let factory = MockWebSocketFactory { url in
            let conn = MockWebSocketConnection { msg, server in
                if case .text(let t) = msg, t.contains("supported_roles") {
                    await server.pushFromServer(.text(#"{"type":"server/hello","payload":{"name":"Direct","version":1}}"#))
                }
            }
            if url.port != 8927 { await conn.close(reason: "no proxy") }
            return conn
        }
        let client = SendspinClient(wsFactory: factory)
        try await client.connect(
            endpoints: SendspinEndpoint.automatic(serverURL: "http://ma.local:8095", token: "t"),
            clientId: "c", playerName: "Glasses")
        #expect(await client.state.status == .connected)
        #expect(await client.state.serverName == "Direct")
        await client.disconnect()
    }

    @Test func authenticatesWithTheProxyBeforeSayingHello() async throws {
        let conn = MockWebSocketConnection { msg, server in
            guard case .text(let t) = msg else { return }
            if t.contains(#""type":"auth""#) { await server.pushFromServer(.text(#"{"type":"auth_ok"}"#)) }
            if t.contains("supported_roles") {
                await server.pushFromServer(.text(#"{"type":"server/hello","payload":{"name":"Proxy","version":1}}"#))
            }
        }
        let client = SendspinClient(wsFactory: MockWebSocketFactory { _ in conn })
        try await client.connect(
            endpoints: [SendspinEndpoint(url: "ws://ma.local:8095/sendspin", authToken: "secret")],
            clientId: "c", playerName: "Glasses")
        let first = await conn.sentMessages.first
        guard case .text(let text)? = first else { Issue.record("no message"); return }
        #expect(text.contains("secret"))
        #expect(await client.state.serverName == "Proxy")
        await client.disconnect()
    }

    @Test func reconnectsAfterTheSocketDrops() async throws {
        let sockets = SocketLog()
        let factory = MockWebSocketFactory { _ in
            let conn = MockWebSocketConnection { msg, server in
                if case .text(let t) = msg, t.contains("supported_roles") {
                    await server.pushFromServer(.text(#"{"type":"server/hello","payload":{"name":"MA","version":1}}"#))
                }
            }
            await sockets.add(conn)
            return conn
        }
        let client = SendspinClient(wsFactory: factory, reconnectPolicy: ReconnectPolicy(baseDelay: 0.01, maxDelay: 0.02))
        try await client.connect(urlString: "ws://ma.local:8927/sendspin", clientId: "c", playerName: "Glasses")
        await sockets.dropLatest()
        #expect(await eventually { await sockets.count == 2 })
        #expect(await eventually { await client.state.status == .connected })
        await client.disconnect()
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(await sockets.count == 2)
    }
}

private actor SocketLog {
    private var all: [MockWebSocketConnection] = []
    var count: Int { all.count }
    func add(_ c: MockWebSocketConnection) { all.append(c) }
    func dropLatest() async { await all.last?.close(reason: "drop") }
}
