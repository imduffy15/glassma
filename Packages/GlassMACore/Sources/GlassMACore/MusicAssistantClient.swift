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
    private var pendingCommands: [String: CheckedContinuation<AnySendableJSON, Error>] = [:]
    private var partialArrays: [String: [Any]] = [:]

    private var serverBaseURL: String = ""
    private var authToken: String = ""
    private var shouldReconnect: Bool = false
    private let reconnectPolicy: ReconnectPolicy
    private var reconnectTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    /// Bumped for every socket, so callbacks from a replaced socket can be told apart and ignored.
    private var generation = 0

    private static let handshakeTimeout: Double = 10
    private static let commandTimeout: Double = 30
    private static let heartbeatInterval: Double = 20
    private static let pingTimeout: Double = 5

    public init(wsFactory: any WebSocketFactory, reconnectPolicy: ReconnectPolicy = ReconnectPolicy()) {
        self.wsFactory = wsFactory
        self.reconnectPolicy = reconnectPolicy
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

    // MARK: - Connection lifecycle

    /// Connects once and throws if that fails. After a success, drops are repaired automatically.
    @discardableResult
    public func connect(serverURL: String, token: String) async throws -> MaServerInfo {
        configure(serverURL: serverURL, token: token)
        setState(.connecting)
        do {
            let info = try await establish()
            shouldReconnect = true
            await fetchInitialState()
            return info
        } catch {
            if !(error is CancellationError) { setState(failureState(for: error)) }
            throw error
        }
    }

    /// Connects in the background and keeps trying until it succeeds, `disconnect()` is called,
    /// or the server rejects the token.
    public func start(serverURL: String, token: String) {
        configure(serverURL: serverURL, token: token)
        shouldReconnect = true
        setState(.connecting)
        scheduleReconnect(immediately: true)
    }

    /// Opens an unauthenticated connection, for the sign-in commands only.
    func connectAnonymously(serverURL: String) async throws -> MaServerInfo {
        configure(serverURL: serverURL, token: "")
        return try await establish(authenticate: false)
    }

    /// Call when the app returns to the foreground or the network changes. iOS closes the sockets
    /// of a suspended app, and a dead one is otherwise only noticed at the next heartbeat.
    public func resume() async {
        guard shouldReconnect else { return }
        if let conn = connection {
            guard case .connected = snapshot.connectionState else { return }
            await probe(conn, generation: generation)
        } else {
            reconnectTask?.cancel()
            reconnectTask = nil
            scheduleReconnect(immediately: true)
        }
    }

    public func disconnect() {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        dropConnection(error: CancellationError())
        snapshot = MusicAssistantSnapshot()
        publishSnapshot()
    }

    private func configure(serverURL: String, token: String) {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        dropConnection(error: CancellationError())
        serverBaseURL = MaURLHelper.normalizeHTTPURL(serverURL)
        authToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func establish(authenticate: Bool = true) async throws -> MaServerInfo {
        dropConnection(error: CancellationError())
        let gen = generation

        guard let wsURL = URL(string: MaURLHelper.webSocketURL(from: serverBaseURL)), wsURL.host != nil else {
            throw TransportError.invalidURL(serverBaseURL)
        }
        let conn = try await wsFactory.connect(to: wsURL)
        do {
            let info = try await conn.withDeadline(Self.handshakeTimeout, waitingFor: "the server") {
                try await receiveServerInfo(conn)
            }
            guard gen == generation else { throw CancellationError() }

            connection = conn
            snapshot.serverInfo = info
            startReceiveLoop(conn, generation: gen)

            if authenticate {
                if info.schemaVersion >= 28 { try await authenticateConnection() }
                guard gen == generation else { throw CancellationError() }
                setState(.connected(info))
                startHeartbeat(conn, generation: gen)
            }
            return info
        } catch {
            if gen == generation { dropConnection(error: error) }
            await conn.close(reason: "Client disconnect")
            throw gen == generation || gen + 1 == generation ? error : CancellationError()
        }
    }

    /// The server introduces itself with the first message on every new socket.
    private func receiveServerInfo(_ conn: any WebSocketConnection) async throws -> MaServerInfo {
        while true {
            guard case .text(let text) = try await conn.receive() else { continue }
            let data = Data(text.utf8)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               obj["server_id"] != nil, obj["schema_version"] != nil
            {
                return try decoder.decode(MaServerInfo.self, from: data)
            }
        }
    }

    private struct AuthRejected: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func authenticateConnection() async throws {
        guard !authToken.isEmpty else { throw AuthRejected(message: "Sign in to continue") }
        setState(.authenticating)
        do {
            let result = try await sendCommand("auth", args: ["token": authToken])
            if result.value as? Bool == false { throw AuthRejected(message: "Your sign-in has expired") }
        } catch let error as MusicAssistantError where error.errorCode != nil {
            throw AuthRejected(message: "Your sign-in has expired")
        }
    }

    private func failureState(for error: Error) -> MaConnectionState {
        .error(message: ConnectionErrorText.describe(error), authRequired: error is AuthRejected)
    }

    private func setState(_ state: MaConnectionState) {
        guard snapshot.connectionState != state else { return }
        snapshot.connectionState = state
        publishSnapshot()
    }

    /// Detaches the current socket and fails whatever was waiting on it.
    private func dropConnection(error: Error) {
        generation += 1
        receiveTask?.cancel()
        receiveTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if let conn = connection {
            connection = nil
            Task { await conn.close(reason: "Client disconnect") }
        }
        let pending = pendingCommands
        pendingCommands.removeAll()
        partialArrays.removeAll()
        for cont in pending.values { cont.resume(throwing: error) }
    }

    private func startReceiveLoop(_ conn: any WebSocketConnection, generation gen: Int) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await conn.receive()
                    if case .text(let text) = msg {
                        await self?.handleIncomingText(text, generation: gen)
                    }
                } catch {
                    await self?.connectionEnded(error, generation: gen)
                    return
                }
            }
        }
    }

    private func connectionEnded(_ error: Error, generation gen: Int) {
        guard gen == generation else { return }
        dropConnection(error: error)
        guard shouldReconnect else { return }
        setState(.reconnecting(reason: ConnectionErrorText.describe(error)))
        scheduleReconnect(immediately: true)
    }

    private func scheduleReconnect(immediately: Bool) {
        guard shouldReconnect, reconnectTask == nil else { return }
        reconnectTask = Task { [weak self] in await self?.runReconnectLoop(immediately: immediately) }
    }

    private func runReconnectLoop(immediately: Bool) async {
        var attempt = 0
        while !Task.isCancelled {
            if attempt > 0 || !immediately {
                try? await reconnectPolicy.sleep(attempt: max(0, attempt - 1))
                if Task.isCancelled { return }
            }
            do {
                _ = try await establish()
                if Task.isCancelled { return }
                reconnectTask = nil
                if connection == nil {
                    // Dropped again before this loop finished.
                    scheduleReconnect(immediately: false)
                } else {
                    await fetchInitialState()
                }
                return
            } catch {
                if Task.isCancelled { return }
                if error is AuthRejected {
                    shouldReconnect = false
                    reconnectTask = nil
                    setState(failureState(for: error))
                    return
                }
                setState(.reconnecting(reason: ConnectionErrorText.describe(error)))
                attempt += 1
            }
        }
    }

    private func startHeartbeat(_ conn: any WebSocketConnection, generation gen: Int) {
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.heartbeatInterval * 1_000_000_000))
                if Task.isCancelled { return }
                await self?.probe(conn, generation: gen)
            }
        }
    }

    private func probe(_ conn: any WebSocketConnection, generation gen: Int) async {
        do {
            try await conn.withDeadline(Self.pingTimeout, waitingFor: "the server") { try await conn.ping() }
        } catch {
            connectionEnded(error, generation: gen)
        }
    }

    private func handleIncomingText(_ text: String, generation gen: Int) {
        guard gen == generation,
              let data = text.data(using: .utf8),
              let rawObj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }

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
    public func sendCommand(_ command: String, args: [String: any Sendable] = [:]) async throws -> AnySendableJSON {
        if connection == nil, shouldReconnect { await waitForReconnect() }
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
                try? await Task.sleep(nanoseconds: UInt64(Self.commandTimeout * 1_000_000_000))
                self.failSingleCommand(messageId, error: TransportError.timeout(command))
            }
        }
    }

    /// A gesture on the glasses can wake the app with a dead socket; give the repair a moment.
    private func waitForReconnect() async {
        for _ in 0..<50 {
            if case .connected = snapshot.connectionState { return }
            guard shouldReconnect else { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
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
