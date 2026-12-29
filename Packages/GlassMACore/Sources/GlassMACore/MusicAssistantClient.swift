import Foundation

public struct MusicAssistantError: Error, LocalizedError, Sendable {
    public let message: String
    public let errorCode: Int?

    public init(_ message: String, errorCode: Int? = nil) {
        self.message = message
        self.errorCode = errorCode
    }

    public var errorDescription: String? { message }
}

public struct MusicAssistantSnapshot: Equatable, Sendable {
    public var connectionState: MaConnectionState = .disconnected
    public var serverInfo: MaServerInfo?
    public var players: [String: MaPlayer] = [:]
    public var queues: [String: MaPlayerQueue] = [:]

    public init() {}
}

/// Async Swift 6 Music Assistant WebSocket protocol client (supports API schema 28..133+).
///
/// Works with any `WebSocketFactory` (real `URLSessionWebSocketFactory` on iOS/macOS,
/// or deterministic in-memory fake transport in Linux/macOS unit tests).
public actor MusicAssistantClient {
    private let wsFactory: any WebSocketFactory
    private let decoder = JSONDecoder()

    public private(set) var snapshot = MusicAssistantSnapshot()
    private var snapshotContinuations: [UUID: AsyncStream<MusicAssistantSnapshot>.Continuation] = [:]

    private var connection: (any WebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var handshakeContinuation: CheckedContinuation<MaServerInfo, Error>?
    private var pendingCommands: [String: CheckedContinuation<AnySendableJSON, Error>] = [:]
    private var partialArrays: [String: [Any]] = [:]

    private var serverBaseURL: String = ""
    private var authToken: String = ""
    private var shouldReconnect: Bool = false

    public init(wsFactory: any WebSocketFactory) {
        self.wsFactory = wsFactory
    }

    public func snapshots() -> AsyncStream<MusicAssistantSnapshot> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.yield(self.snapshot)
            self.snapshotContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeContinuation(id) }
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        snapshotContinuations.removeValue(forKey: id)
    }

    private func publishSnapshot() {
        let current = snapshot
        for cont in snapshotContinuations.values {
            cont.yield(current)
        }
    }

    public func connect(serverURL: String, token: String) async throws -> MaServerInfo {
        await disconnectInternal(keepReconnect: false)
        serverBaseURL = MaURLHelper.normalizeHTTPURL(serverURL)
        authToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        shouldReconnect = true

        guard let wsURL = URL(string: MaURLHelper.webSocketURL(from: serverBaseURL)) else {
            throw TransportError.invalidURL(serverBaseURL)
        }

        snapshot.connectionState = .connecting
        publishSnapshot()

        let conn = try await wsFactory.connect(to: wsURL)
        connection = conn

        startReceiveLoop(conn)

        let info: MaServerInfo
        do {
            info = try await awaitHandshake()
        } catch {
            snapshot.connectionState = .error(message: error.localizedDescription, authRequired: false)
            publishSnapshot()
            await disconnectInternal(keepReconnect: false)
            throw error
        }

        snapshot.serverInfo = info
        if info.schemaVersion >= 28 {
            if authToken.isEmpty {
                let msg = "Sign in or provide a Music Assistant access token"
                snapshot.connectionState = .error(message: msg, authRequired: true)
                publishSnapshot()
                await disconnectInternal(keepReconnect: false)
                throw MusicAssistantError(msg)
            }
            snapshot.connectionState = .authenticating
            publishSnapshot()
            do {
                let res = try await sendCommand("auth", args: ["token": authToken])
                if let ok = res.value as? Bool, ok == false {
                    throw MusicAssistantError("Authentication failed — invalid or expired token")
                }
            } catch {
                snapshot.connectionState = .error(message: error.localizedDescription, authRequired: true)
                publishSnapshot()
                await disconnectInternal(keepReconnect: false)
                throw error
            }
        }

        snapshot.connectionState = .connected(info)
        publishSnapshot()
        await fetchInitialState()
        return info
    }

    public func disconnect() async {
        await disconnectInternal(keepReconnect: false)
        snapshot.connectionState = .disconnected
        publishSnapshot()
    }

    private func disconnectInternal(keepReconnect: Bool) async {
        shouldReconnect = keepReconnect
        receiveTask?.cancel()
        receiveTask = nil
        if let conn = connection {
            connection = nil
            await conn.close(reason: "Client disconnect")
        }
        failAllPending(MusicAssistantError("Disconnected"))
    }

    private func failAllPending(_ error: Error) {
        if let hs = handshakeContinuation {
            handshakeContinuation = nil
            hs.resume(throwing: error)
        }
        let pending = pendingCommands
        pendingCommands.removeAll()
        partialArrays.removeAll()
        for cont in pending.values {
            cont.resume(throwing: error)
        }
    }

    private func awaitHandshake() async throws -> MaServerInfo {
        if let info = snapshot.serverInfo, handshakeContinuation == nil {
            return info
        }
        return try await withCheckedThrowingContinuation { cont in
            self.handshakeContinuation = cont
        }
    }

    private func startReceiveLoop(_ conn: any WebSocketConnection) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await conn.receive()
                    if case .text(let text) = msg {
                        await self?.handleIncomingText(text)
                    }
                } catch {
                    await self?.handleSocketEnded(error)
                    break
                }
            }
        }
    }

    private func handleSocketEnded(_ error: Error) {
        failAllPending(error)
        if connection != nil {
            connection = nil
            if case .error = snapshot.connectionState {
                // Keep existing auth error
            } else {
                snapshot.connectionState = .error(message: error.localizedDescription, authRequired: false)
                publishSnapshot()
            }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }

        // Initial ServerInfoMessage
        if rawObj["server_id"] != nil && rawObj["schema_version"] != nil {
            if let info = try? decoder.decode(MaServerInfo.self, from: data) {
                snapshot.serverInfo = info
                if let hs = handshakeContinuation {
                    handshakeContinuation = nil
                    hs.resume(returning: info)
                }
            }
            return
        }

        // Command result message
        if let messageId = rawObj["message_id"] as? String {
            guard let cont = pendingCommands[messageId] else {
                partialArrays.removeValue(forKey: messageId)
                return
            }

            if let errorCode = rawObj["error_code"] as? Int {
                partialArrays.removeValue(forKey: messageId)
                pendingCommands.removeValue(forKey: messageId)
                let details = (rawObj["details"] as? String) ?? "Command failed (error \(errorCode))"
                cont.resume(throwing: MusicAssistantError(details, errorCode: errorCode))
                return
            }

            let isPartial = (rawObj["partial"] as? Bool) ?? false
            let resultValue = rawObj["result"]

            if isPartial, let arr = resultValue as? [Any] {
                var acc = partialArrays[messageId] ?? []
                acc.append(contentsOf: arr)
                partialArrays[messageId] = acc
                return
            }

            pendingCommands.removeValue(forKey: messageId)
            if var acc = partialArrays.removeValue(forKey: messageId), let arr = resultValue as? [Any] {
                acc.append(contentsOf: arr)
                cont.resume(returning: AnySendableJSON(acc))
            } else {
                cont.resume(returning: AnySendableJSON(resultValue))
            }
            return
        }

        // Event message
        if let eventName = rawObj["event"] as? String {
            let objectId = rawObj["object_id"] as? String
            handleEvent(name: eventName, objectId: objectId, data: rawObj["data"])
        }
    }

    private func handleEvent(name: String, objectId: String?, data: Any?) {
        switch name {
        case "player_added", "player_updated":
            guard let objectId,
                  let dict = data as? [String: Any],
                  let jsonData = try? JSONSerialization.data(withJSONObject: dict),
                  let player = try? decoder.decode(MaPlayer.self, from: jsonData)
            else { return }
            snapshot.players[objectId] = player
            publishSnapshot()

        case "player_removed":
            guard let objectId else { return }
            snapshot.players.removeValue(forKey: objectId)
            snapshot.queues.removeValue(forKey: objectId)
            publishSnapshot()

        case "queue_added", "queue_updated":
            guard let objectId,
                  let dict = data as? [String: Any],
                  let jsonData = try? JSONSerialization.data(withJSONObject: dict),
                  let queue = try? decoder.decode(MaPlayerQueue.self, from: jsonData)
            else { return }
            snapshot.queues[objectId] = queue
            publishSnapshot()

        case "queue_time_updated":
            guard let objectId, let elapsed = data as? Double else { return }
            if var existing = snapshot.queues[objectId] {
                existing.elapsedTime = elapsed
                snapshot.queues[objectId] = existing
                publishSnapshot()
            }

        default:
            break
        }
    }

    public func fetchInitialState() async {
        if let rawPlayers = try? await sendCommand("players/all"),
           let arr = rawPlayers.value as? [Any],
           let data = try? JSONSerialization.data(withJSONObject: arr),
           let decoded = try? decoder.decode([MaPlayer].self, from: data)
        {
            snapshot.players = Dictionary(uniqueKeysWithValues: decoded.map { ($0.playerId, $0) })
        }

        if let rawQueues = try? await sendCommand("player_queues/all"),
           let arr = rawQueues.value as? [Any],
           let data = try? JSONSerialization.data(withJSONObject: arr),
           let decoded = try? decoder.decode([MaPlayerQueue].self, from: data)
        {
            snapshot.queues = Dictionary(uniqueKeysWithValues: decoded.map { ($0.queueId, $0) })
        }
        publishSnapshot()
    }

    @discardableResult
    public func sendCommand(_ command: String, args: [String: Any] = [:]) async throws -> AnySendableJSON {
        guard let conn = connection else {
            throw MusicAssistantError("Not connected to Music Assistant")
        }
        let messageId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var payload: [String: Any] = [
            "message_id": messageId,
            "command": command,
        ]
        if !args.isEmpty {
            payload["args"] = args
        }
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        guard let text = String(data: jsonData, encoding: .utf8) else {
            throw MusicAssistantError("Failed to encode command \(command)")
        }

        return try await withCheckedThrowingContinuation { cont in
            self.pendingCommands[messageId] = cont
            Task {
                do {
                    try await conn.send(.text(text))
                } catch {
                    self.failSingleCommand(messageId, error: error)
                }
            }
        }
    }

    private func failSingleCommand(_ messageId: String, error: Error) {
        partialArrays.removeValue(forKey: messageId)
        if let cont = pendingCommands.removeValue(forKey: messageId) {
            cont.resume(throwing: error)
        }
    }

    // MARK: - Player & Queue Commands

    public func play(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/play", args: ["player_id": playerId])
    }

    public func pause(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/pause", args: ["player_id": playerId])
    }

    public func playPause(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/play_pause", args: ["player_id": playerId])
    }

    public func stop(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/stop", args: ["player_id": playerId])
    }

    public func nextTrack(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/next", args: ["player_id": playerId])
    }

    public func previousTrack(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/previous", args: ["player_id": playerId])
    }

    public func setVolume(playerId: String, level: Int) async throws {
        _ = try await sendCommand("players/cmd/volume_set", args: [
            "player_id": playerId,
            "volume_level": min(max(level, 0), 100),
        ])
    }

    public func setMute(playerId: String, muted: Bool) async throws {
        _ = try await sendCommand("players/cmd/volume_mute", args: [
            "player_id": playerId,
            "muted": muted,
        ])
    }

    public func seek(playerId: String, positionSeconds: Int) async throws {
        _ = try await sendCommand("players/cmd/seek", args: [
            "player_id": playerId,
            "position": max(0, positionSeconds),
        ])
    }

    public func setShuffle(queueId: String, enabled: Bool) async throws {
        _ = try await sendCommand("player_queues/shuffle", args: [
            "queue_id": queueId,
            "shuffle_enabled": enabled,
        ])
    }

    public func setRepeat(queueId: String, mode: String) async throws {
        _ = try await sendCommand("player_queues/repeat", args: [
            "queue_id": queueId,
            "repeat_mode": mode,
        ])
    }

    public func groupPlayer(playerId: String, targetPlayerId: String) async throws {
        _ = try await sendCommand("players/cmd/group", args: [
            "player_id": playerId,
            "target_player": targetPlayerId,
        ])
    }

    public func ungroupPlayer(playerId: String) async throws {
        _ = try await sendCommand("players/cmd/ungroup", args: ["player_id": playerId])
    }

    public func transferQueue(sourceQueueId: String, targetQueueId: String, autoPlay: Bool = true) async throws {
        _ = try await sendCommand("player_queues/transfer", args: [
            "source_queue_id": sourceQueueId,
            "target_queue_id": targetQueueId,
            "auto_play": autoPlay,
        ])
    }

    public func search(
        query: String,
        mediaTypes: [String] = ["track", "playlist", "album", "artist", "radio"],
        limit: Int = 15
    ) async throws -> MaSearchResults {
        let res = try await sendCommand("music/search", args: [
            "search_query": query,
            "media_types": mediaTypes,
            "limit": limit,
        ])
        guard let dict = res.value as? [String: Any] else {
            return MaSearchResults()
        }
        let data = try JSONSerialization.data(withJSONObject: dict)
        return try decoder.decode(MaSearchResults.self, from: data)
    }

    public func playMedia(
        queueId: String,
        mediaURI: String,
        option: String = "replace",
        radioMode: Bool = false
    ) async throws {
        let effectiveURI = if radioMode && !mediaURI.hasPrefix("radio_playlist://") {
            "radio_playlist://playlist/\(mediaURI)"
        } else {
            mediaURI
        }
        _ = try await sendCommand("player_queues/play_media", args: [
            "queue_id": queueId,
            "media": effectiveURI,
            "option": option,
        ])
    }

    public func libraryItems(category: MaLibraryCategory, limit: Int = 50) async throws -> [MaMediaItem] {
        let res = try await sendCommand(category.command, args: [
            "limit": limit,
            "offset": 0,
        ])
        guard let arr = res.value as? [Any] else { return [] }
        let data = try JSONSerialization.data(withJSONObject: arr)
        return try decoder.decode([MaMediaItem].self, from: data)
    }

    public func resolveImageURL(_ image: MaImage?, size: Int = 512) -> String? {
        MaURLHelper.resolveImageURL(
            image: image,
            serverBaseURL: serverBaseURL.isEmpty ? (snapshot.serverInfo?.baseUrl ?? "") : serverBaseURL,
            schemaVersion: snapshot.serverInfo?.schemaVersion ?? 0,
            size: size
        )
    }
}

public struct AnySendableJSON: @unchecked Sendable {
    public let value: Any?
    public init(_ value: Any?) { self.value = value }
}

#if canImport(Darwin)
public enum MusicAssistantAuthHelper {
    /// Logs in via `POST /auth/login` and exchanges the session token for a long-lived token.
    public static func loginAndCreateLongLivedToken(
        serverURL: String,
        username: String,
        password: String,
        tokenName: String = "GlassMA (Ray-Ban Meta Gen 2)"
    ) async throws -> String {
        let base = MaURLHelper.normalizeHTTPURL(serverURL)
        guard let loginURL = URL(string: "\(base)/auth/login") else {
            throw TransportError.invalidURL(base)
        }
        var req = URLRequest(url: loginURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let bodyObj: [String: Any] = [
            "username": username,
            "password": password,
            "credentials": ["username": username, "password": password],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw MusicAssistantError("Invalid HTTP response from Music Assistant")
        }
        if http.statusCode == 401 {
            throw MusicAssistantError("Invalid username or password")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw TransportError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessionToken = (obj["token"] as? String) ?? (obj["access_token"] as? String)
        else {
            throw MusicAssistantError("Login response did not contain an access token")
        }

        // Best-effort upgrade to a long-lived token
        let tempClient = MusicAssistantClient(wsFactory: URLSessionWebSocketFactory())
        do {
            _ = try await tempClient.connect(serverURL: base, token: sessionToken)
            let created = try await tempClient.sendCommand("auth/token/create", args: ["name": tokenName])
            await tempClient.disconnect()
            if let longLived = created.value as? String, !longLived.isEmpty {
                return longLived
            }
        } catch {
            await tempClient.disconnect()
        }
        return sessionToken
    }
}
#endif
