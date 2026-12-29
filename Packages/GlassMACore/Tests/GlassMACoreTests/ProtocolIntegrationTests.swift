import Foundation
import Testing
@testable import GlassMACore

/// Deterministic in-memory WebSocket connection for cross-platform protocol testing.
actor MockWebSocketConnection: WebSocketConnection {
    private let onClientMessage: @Sendable (WebSocketMessage, MockWebSocketConnection) async -> Void
    private var incomingQueue: [WebSocketMessage] = []
    private var receiveContinuation: CheckedContinuation<WebSocketMessage, Error>?
    private var closed = false
    public private(set) var sentMessages: [WebSocketMessage] = []

    init(onClientMessage: @escaping @Sendable (WebSocketMessage, MockWebSocketConnection) async -> Void) {
        self.onClientMessage = onClientMessage
    }

    func pushFromServer(_ msg: WebSocketMessage) {
        if let cont = receiveContinuation {
            receiveContinuation = nil
            cont.resume(returning: msg)
        } else {
            incomingQueue.append(msg)
        }
    }

    func send(_ message: WebSocketMessage) async throws {
        if closed { throw TransportError.closed("mock closed") }
        sentMessages.append(message)
        await onClientMessage(message, self)
    }

    func receive() async throws -> WebSocketMessage {
        if !incomingQueue.isEmpty {
            return incomingQueue.removeFirst()
        }
        if closed { throw TransportError.closed("mock closed") }
        return try await withCheckedThrowingContinuation { cont in
            self.receiveContinuation = cont
        }
    }

    func close(reason: String) async {
        closed = true
        if let cont = receiveContinuation {
            receiveContinuation = nil
            cont.resume(throwing: TransportError.closed(reason))
        }
    }
}

final class MockWebSocketFactory: WebSocketFactory, @unchecked Sendable {
    private let builder: @Sendable (URL) async -> MockWebSocketConnection
    init(_ builder: @escaping @Sendable (URL) async -> MockWebSocketConnection) {
        self.builder = builder
    }
    func connect(to url: URL) async throws -> any WebSocketConnection {
        await builder(url)
    }
}

@Suite("MusicAssistant & Sendspin Protocol")
struct ProtocolIntegrationTests {
    @Test func urlHelpersNormalizeAndResolveImageProxy() {
        #expect(MaURLHelper.webSocketURL(from: "http://192.168.1.10:8095") == "ws://192.168.1.10:8095/ws")
        #expect(MaURLHelper.webSocketURL(from: "https://ma.example.com/") == "wss://ma.example.com/ws")
        #expect(MaURLHelper.deriveSendspinURL(from: "http://192.168.1.10:8095") == "ws://192.168.1.10:8927/sendspin")

        let proxyImg = MaImage(path: "cover.jpg", provider: "library", proxyId: "px123")
        #expect(
            MaURLHelper.resolveImageURL(image: proxyImg, serverBaseURL: "http://192.168.1.10:8095", schemaVersion: 133, size: 256)
                == "http://192.168.1.10:8095/imageproxy/px123?size=256"
        )
    }

    @Test func typedAddressesGetTheUsualPorts() {
        #expect(MaURLHelper.candidateURLs(for: " ma.local ") == ["https://ma.local", "http://ma.local:8095"])
        #expect(MaURLHelper.candidateURLs(for: "10.0.0.2:9000") == ["https://10.0.0.2:9000", "http://10.0.0.2:9000"])
        #expect(MaURLHelper.candidateURLs(for: "https://ma.example.com/") == ["https://ma.example.com"])
        #expect(MaURLHelper.candidateURLs(for: "  ").isEmpty)
    }

    @Test func disguisedPublicHostsAreNotLocal() {
        for host in ["134744072", "0x08080808", "010.8.8.8", "8.8", "0x8.8.8.8", "10.1", "fe8::1", "fc::1",
                     "::ffff:8.8.8.8", "evil\u{3002}com", "evil.com%2f.local", ""] {
            #expect(!MaURLHelper.isLocalHost(host), "\(host)")
        }
    }

    @Test func schemesAreReadWhateverTheirCase() {
        #expect(MaURLHelper.candidateURLs(for: "HTTPS://ma.example.com/") == ["https://ma.example.com"])
        #expect(MaURLHelper.webSocketURL(from: "HTTPS://ma.example.com") == "wss://ma.example.com/ws")
        #expect(MaURLHelper.candidateURLs(for: "ftp://ma.local").isEmpty)
    }

    @Test func announcedAddressesAreChecked() {
        #expect(MaURLHelper.announcedURL("http://10.0.0.2:8095") == "http://10.0.0.2:8095")
        #expect(MaURLHelper.announcedURL("HTTPS://ma.example.com/") == "https://ma.example.com")
        for url in ["http://ma.example.com", "https://ma.local@evil.com", "https://evil.com/?ma.local",
                    "https://evil.com/#ma.local", "https://evil\u{3002}com", "ftp://ma.local", "ma.local", "https://"] {
            #expect(MaURLHelper.announcedURL(url) == nil, "\(url)")
        }
    }

    #if canImport(Darwin)
    @Test func badCertificatesNeverLeadToAnUnencryptedRetry() {
        #expect(ConnectionErrorText.isUntrustedCertificate(URLError(.serverCertificateUntrusted)))
        #expect(ConnectionErrorText.isUntrustedCertificate(URLError(.serverCertificateHasBadDate)))
        #expect(!ConnectionErrorText.isUntrustedCertificate(URLError(.cannotConnectToHost)))
        // What an ordinary HTTP server answers to a TLS handshake.
        #expect(!ConnectionErrorText.isUntrustedCertificate(URLError(.secureConnectionFailed)))
    }
    #endif

    @Test func publicServersAreNeverTriedWithoutEncryption() {
        #expect(MaURLHelper.candidateURLs(for: "ma.example.com") == ["https://ma.example.com"])
        #expect(MaURLHelper.candidateURLs(for: "ma.example.com:8095") == ["https://ma.example.com:8095"])
        #expect(MaURLHelper.candidateURLs(for: "http://ma.example.com") == ["http://ma.example.com"])
        for host in ["8.8.8.8", "172.32.0.1", "fdic.gov", "10.example.com", "2001:db8::1"] {
            #expect(!MaURLHelper.isLocalHost(host), "\(host)")
        }
        for host in ["homeassistant", "ma.lan", "172.20.1.1", "[fd00::1]", "localhost"] {
            #expect(MaURLHelper.isLocalHost(host), "\(host)")
        }
    }

    @Test func musicAssistantAuthenticatesReassemblesPartialResultsAndHandlesEvents() async throws {
        let factory = MockWebSocketFactory { _ in
            let conn = MockWebSocketConnection { msg, server in
                guard case .text(let text) = msg,
                      let data = text.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = obj["message_id"] as? String,
                      let cmd = obj["command"] as? String
                else { return }

                switch cmd {
                case "auth":
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","result":true}"#))
                case "players/all":
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","partial":true,"result":[{"player_id":"glassma-1","provider":"sendspin","name":"Ray-Ban Meta Gen 2","available":true,"state":"idle","volume_level":80,"enabled":true}]}"#))
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","partial":false,"result":[{"player_id":"living-1","provider":"sonos","name":"Living Room","available":true,"state":"playing","volume_level":45,"enabled":true}]}"#))
                case "player_queues/all":
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","result":[]}"#))
                case "music/search":
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","result":{"tracks":[{"item_id":"t1","provider":"spotify","name":"Around the World","media_type":"track","uri":"spotify://track/t1","artists":[{"item_id":"a1","name":"Daft Punk"}]}]}}"#))
                    await server.pushFromServer(.text(#"{"event":"player_updated","object_id":"glassma-1","data":{"player_id":"glassma-1","provider":"sendspin","name":"Ray-Ban Meta Gen 2","available":true,"state":"playing","volume_level":72,"enabled":true}}"#))
                default:
                    await server.pushFromServer(.text(#"{"message_id":"\#(id)","result":null}"#))
                }
            }
            // Server sends ServerInfoMessage immediately upon WebSocket connect
            await conn.pushFromServer(.text(#"{"server_id":"srv-1","server_version":"2.11.2","schema_version":133,"min_supported_schema_version":28,"base_url":"http://192.168.1.10:8095","name":"Music Assistant (k3s)"}"#))
            return conn
        }

        let client = MusicAssistantClient(wsFactory: factory)
        let info = try await client.connect(serverURL: "http://192.168.1.10:8095", token: "tok-123")
        #expect(info.serverVersion == "2.11.2")
        #expect(info.schemaVersion == 133)

        let snap = await client.snapshot
        #expect(snap.players.count == 2)
        #expect(snap.players["glassma-1"]?.name == "Ray-Ban Meta Gen 2")
        #expect(snap.players["living-1"]?.isPlaying == true)

        let search = try await client.search(query: "Daft Punk")
        #expect(search.bestMatch()?.name == "Around the World")
        #expect(search.bestMatch()?.artistDisplay == "Daft Punk")

        // Give event loop a brief moment to process pushed player_updated event
        try await Task.sleep(nanoseconds: 50_000_000)
        let updatedSnap = await client.snapshot
        #expect(updatedSnap.players["glassma-1"]?.isPlaying == true)
        #expect(updatedSnap.players["glassma-1"]?.volumeLevel == 72)

        await client.disconnect()
    }

    @Test func sendspinCompletesV1HandshakeClockSyncAndMetadata() async throws {
        let factory = MockWebSocketFactory { _ in
            MockWebSocketConnection { msg, server in
                guard case .text(let text) = msg,
                      let data = text.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let type = obj["type"] as? String,
                      let payload = obj["payload"] as? [String: Any]
                else { return }

                switch type {
                case "client/hello":
                    await server.pushFromServer(.text(#"{"type":"server/hello","payload":{"server_id":"s1","name":"Music Assistant (k3s)","version":1,"connection_reason":"discovery","active_roles":["player@v1","controller@v1","metadata@v1"]}}"#))
                    await server.pushFromServer(.text(#"{"type":"group/update","payload":{"playback_state":"playing","group_id":"g1","group_name":"Ray-Ban Meta Gen 2"}}"#))
                    await server.pushFromServer(.text(#"{"type":"server/state","payload":{"metadata":{"timestamp":1000,"title":"Instant Crush","artist":"Daft Punk","album":"Random Access Memories"}}}"#))
                    await server.pushFromServer(.text(#"{"type":"server/command","payload":{"player":{"command":"volume","volume":64}}}"#))
                case "client/time":
                    if let t1 = (payload["client_transmitted"] as? NSNumber)?.int64Value {
                        await server.pushFromServer(.text(#"{"type":"server/time","payload":{"client_transmitted":\#(t1),"server_received":\#(t1 + 500_000),"server_transmitted":\#(t1 + 500_100)}}"#))
                    }
                default:
                    break
                }
            }
        }

        let client = SendspinClient(wsFactory: factory)
        try await client.connect(
            urlString: "ws://192.168.1.10:8927/sendspin",
            clientId: "glassma-test-1",
            playerName: "Ray-Ban Meta Gen 2"
        )

        // Wait until time-sync burst finishes and server commands are applied
        var finalState = await client.state
        for _ in 0..<40 {
            finalState = await client.state
            if finalState.status == .connected && finalState.clockSynced && finalState.volume == 64 && finalState.metadata.title == "Instant Crush" {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        #expect(finalState.status == .connected)
        #expect(finalState.serverName == "Music Assistant (k3s)")
        #expect(finalState.clockSynced)
        #expect(finalState.volume == 64)
        #expect(finalState.metadata.title == "Instant Crush")
        #expect(finalState.metadata.artist == "Daft Punk")
        #expect(finalState.playbackState == "playing")

        await client.disconnect()
    }
}
