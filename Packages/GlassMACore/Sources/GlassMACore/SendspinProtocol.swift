import Foundation

public enum SendspinConnectionStatus: String, Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case error
}

public struct SendspinStreamFormat: Equatable, Sendable {
    public let codec: String
    public let sampleRate: Int
    public let channels: Int
    public let bitDepth: Int

    public init(codec: String = "pcm", sampleRate: Int = 48_000, channels: Int = 2, bitDepth: Int = 16) {
        self.codec = codec
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitDepth = bitDepth
    }
}

public struct SendspinMetadata: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var artworkUrl: String?
    public var trackProgressMs: Int64?
    public var trackDurationMs: Int64?

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        artworkUrl: String? = nil,
        trackProgressMs: Int64? = nil,
        trackDurationMs: Int64? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkUrl = artworkUrl
        self.trackProgressMs = trackProgressMs
        self.trackDurationMs = trackDurationMs
    }
}

public struct SendspinState: Equatable, Sendable {
    public var status: SendspinConnectionStatus = .disconnected
    public var serverName: String?
    public var clientId: String = ""
    public var playerName: String = "Glasses"
    public var groupId: String?
    public var groupName: String?
    public var playbackState: String = "stopped"
    public var isStreamingAudio: Bool = false
    public var volume: Int = 80
    public var muted: Bool = false
    public var repeatMode: String = "off"
    public var shuffle: Bool = false
    public var metadata: SendspinMetadata = SendspinMetadata()
    public var clockSynced: Bool = false
    public var rttMs: Double = 0
    public var streamFormat: SendspinStreamFormat?
    public var errorMessage: String?

    public init() {}
}

public enum SendspinAudioEvent: Sendable {
    case streamStarted(SendspinStreamFormat)
    case audioFrame(SendspinAudioFrame)
    case clearBuffer(fromServerTimestampUs: Int64?)
    case streamEnded
    case volumeChanged(volume: Int, muted: Bool)
    case outputDelayChanged(delayMs: Int)
}

/// Where to reach a Sendspin server, and the token its Music Assistant proxy wants, if any.
public struct SendspinEndpoint: Equatable, Sendable {
    public let url: String
    public let authToken: String?

    public init(url: String, authToken: String? = nil) {
        self.url = url
        self.authToken = authToken
    }

    /// The proxy on the Music Assistant address first (works over HTTPS and needs no extra port),
    /// then the standalone Sendspin port of older servers. That port is unencrypted, so it is never
    /// a silent fallback for a server the user reaches over HTTPS.
    public static func automatic(serverURL: String, token: String) -> [SendspinEndpoint] {
        var ws = MaURLHelper.webSocketURL(from: serverURL)
        ws.removeLast("/ws".count)
        let proxy = SendspinEndpoint(url: "\(ws)/sendspin", authToken: token)
        guard ws.hasPrefix("ws://") else { return [proxy] }
        let direct = MaURLHelper.deriveSendspinURL(from: serverURL).map { SendspinEndpoint(url: $0) }
        return [proxy] + (direct.map { [$0] } ?? [])
    }
}

/// Native Sendspin WebSocket protocol client that registers the user's Meta Ray-Ban Gen 2
/// glasses as a synchronized Music Assistant audio player (`player@v1`, `controller@v1`, `metadata@v1`).
public actor SendspinClient {
    private let wsFactory: any WebSocketFactory
    public let clockSync: ClockSync

    public private(set) var state = SendspinState()
    private var stateContinuations: [UUID: AsyncStream<SendspinState>.Continuation] = [:]
    private var audioEventHandler: (@Sendable (SendspinAudioEvent) -> Void)?

    private var connection: (any WebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var timeSyncTask: Task<Void, Never>?
    private var keepAliveTask: Task<Void, Never>?

    private var headerMode: SendspinBinaryHeaderMode = .v1Legacy
    private var inFlightTimeProbeT1: Int64?
    private var timeBurstRemaining: Int = 0

    private let burstSize = 6
    private let timeSyncIntervalNs: UInt64 = 9_000_000_000
    private let keepAliveIntervalNs: UInt64 = 5_000_000_000

    private let reconnectPolicy: ReconnectPolicy
    private var reconnectTask: Task<Void, Never>?
    private var endpoints: [SendspinEndpoint] = []
    /// Bumped for every socket, so callbacks from a replaced socket are ignored.
    private var generation = 0
    private static let handshakeTimeout: Double = 8

    public init(
        wsFactory: any WebSocketFactory,
        clockSync: ClockSync = ClockSync(),
        reconnectPolicy: ReconnectPolicy = ReconnectPolicy()
    ) {
        self.wsFactory = wsFactory
        self.reconnectPolicy = reconnectPolicy
        self.clockSync = clockSync
    }

    public func setAudioEventHandler(_ handler: (@Sendable (SendspinAudioEvent) -> Void)?) {
        self.audioEventHandler = handler
    }

    public func setBluetoothOutputDelayMs(_ delayMs: Int) {
        clockSync.outputDelayUs = Int64(delayMs) * 1_000
    }

    public func states() -> AsyncStream<SendspinState> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.yield(self.state)
            self.stateContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeStateContinuation(id) }
            }
        }
    }

    private func removeStateContinuation(_ id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }

    private func publishState() {
        let current = state
        for cont in stateContinuations.values {
            cont.yield(current)
        }
    }

    public func connect(urlString: String, clientId: String, playerName: String) async throws {
        try await connect(endpoints: [SendspinEndpoint(url: urlString)], clientId: clientId, playerName: playerName)
    }

    /// Tries each endpoint once and throws if none works. After a success, drops are repaired automatically.
    public func connect(endpoints: [SendspinEndpoint], clientId: String, playerName: String) async throws {
        await configure(endpoints: endpoints, clientId: clientId, playerName: playerName)
        do {
            try await establish()
        } catch {
            if !(error is CancellationError) {
                self.endpoints = []
                state.status = .error
                state.errorMessage = ConnectionErrorText.describe(error)
                publishState()
            }
            throw error
        }
    }

    /// Connects in the background and keeps trying until `disconnect()` is called.
    public func start(endpoints: [SendspinEndpoint], clientId: String, playerName: String) async {
        await configure(endpoints: endpoints, clientId: clientId, playerName: playerName)
        scheduleReconnect()
    }

    /// Call when the app returns to the foreground or the network changes.
    public func resume() async {
        guard !endpoints.isEmpty else { return }
        if let conn = connection {
            let gen = generation
            do {
                try await conn.withDeadline(5, waitingFor: "the server") { try await conn.ping() }
            } catch {
                handleSocketFailure(error, generation: gen)
            }
        } else {
            reconnectTask?.cancel()
            reconnectTask = nil
            scheduleReconnect()
        }
    }

    public func disconnect(reason: String = "user_request") async {
        endpoints = []
        reconnectTask?.cancel()
        reconnectTask = nil
        let old = connection
        detachConnection()
        state.status = .disconnected
        state.errorMessage = nil
        publishState()
        if let old {
            try? await sendJSON(["type": "client/goodbye", "payload": ["reason": reason]], over: old)
            await old.close(reason: reason)
        }
    }

    private func configure(endpoints: [SendspinEndpoint], clientId: String, playerName: String) async {
        await disconnect(reason: "restart")
        let name = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoints = endpoints
        state.clientId = clientId.trimmingCharacters(in: .whitespacesAndNewlines)
        state.playerName = name.isEmpty ? "Glasses" : name
        state.status = .connecting
        publishState()
    }

    private func detachConnection() {
        generation += 1
        timeSyncTask?.cancel()
        timeSyncTask = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        connection = nil
        clockSync.reset()
        audioEventHandler?(.streamEnded)
        state.isStreamingAudio = false
        state.clockSynced = false
    }

    private func establish() async throws {
        var firstError: Error?
        for endpoint in endpoints {
            do {
                try await establish(endpoint)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                firstError = firstError ?? error
            }
        }
        throw firstError ?? TransportError.invalidURL("")
    }

    private func establish(_ endpoint: SendspinEndpoint) async throws {
        detachConnection()
        let gen = generation
        guard let url = URL(string: endpoint.url.trimmingCharacters(in: .whitespacesAndNewlines)), url.host != nil else {
            throw TransportError.invalidURL(endpoint.url)
        }
        let conn = try await wsFactory.connect(to: url)
        do {
            try await conn.withDeadline(Self.handshakeTimeout, waitingFor: "Sendspin") {
                if let token = endpoint.authToken {
                    try await sendJSON(["type": "auth", "token": token], over: conn)
                    _ = try await receiveText(ofType: "auth_ok", from: conn)
                }
                try await sendClientHello(conn)
                let hello = try await receiveText(ofType: "server/hello", from: conn)
                guard gen == generation else { throw CancellationError() }
                connection = conn
                await handleTextMessage(hello, receivedUs: clockSync.nowUs())
            }
            guard gen == generation else { throw CancellationError() }
            startReceiveLoop(conn, generation: gen)
        } catch {
            await conn.close(reason: "handshake_failed")
            guard gen == generation else { throw CancellationError() }
            detachConnection()
            throw error
        }
    }

    private func receiveText(ofType type: String, from conn: any WebSocketConnection) async throws -> String {
        while true {
            guard case .text(let text) = try await conn.receive() else { continue }
            let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            if obj?["type"] as? String == type { return text }
        }
    }

    private func scheduleReconnect() {
        guard !endpoints.isEmpty, reconnectTask == nil else { return }
        reconnectTask = Task { [weak self] in await self?.runReconnectLoop() }
    }

    private func runReconnectLoop() async {
        var attempt = 0
        while !Task.isCancelled {
            do {
                try await establish()
                if Task.isCancelled { return }
                reconnectTask = nil
                if connection == nil { scheduleReconnect() }
                return
            } catch {
                if Task.isCancelled { return }
                state.status = .connecting
                state.errorMessage = ConnectionErrorText.describe(error)
                publishState()
                try? await reconnectPolicy.sleep(attempt: attempt)
                attempt += 1
            }
        }
    }

    public func setLocalVolume(_ volume: Int, muted: Bool? = nil) async {
        let clamped = min(max(volume, 0), 100)
        state.volume = clamped
        if let muted { state.muted = muted }
        publishState()
        audioEventHandler?(.volumeChanged(volume: state.volume, muted: state.muted))
        await sendClientState()
    }

    public func sendControllerCommand(_ command: String, extraArgs: [String: Any] = [:]) async {
        guard let conn = connection else { return }
        var controllerObj: [String: Any] = ["command": command]
        for (k, v) in extraArgs { controllerObj[k] = v }
        try? await sendJSON(
            ["type": "client/command", "payload": ["controller": controllerObj]],
            over: conn
        )
    }

    private func sendClientHello(_ conn: any WebSocketConnection) async throws {
        let hello: [String: Any] = [
            "type": "client/hello",
            "payload": [
                "client_id": state.clientId,
                "name": state.playerName,
                "version": 1,
                "supported_roles": ["player@v1", "controller@v1", "metadata@v1"],
                "device_info": [
                    "product_name": "GlassMA",
                    "manufacturer": "GlassMA",
                    "software_version": "1.0.0",
                ],
                "player@v1_support": [
                    "supported_formats": [
                        ["codec": "pcm", "channels": 2, "sample_rate": 48000, "bit_depth": 16],
                        ["codec": "pcm", "channels": 2, "sample_rate": 44100, "bit_depth": 16],
                    ],
                    "buffer_capacity": 1_048_576,
                    "supported_commands": ["volume", "mute"],
                ],
            ],
        ]
        try await sendJSON(hello, over: conn)
    }

    private func startReceiveLoop(_ conn: any WebSocketConnection, generation gen: Int) {
        receiveTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let msg = try await conn.receive()
                    guard !Task.isCancelled else { return }
                    await self?.handleMessage(msg)
                } catch {
                    await self?.handleSocketFailure(error, generation: gen)
                    return
                }
            }
        }
    }

    private func handleSocketFailure(_ error: Error, generation gen: Int) {
        guard gen == generation else { return }
        detachConnection()
        state.status = .connecting
        state.errorMessage = ConnectionErrorText.describe(error)
        publishState()
        scheduleReconnect()
    }

    private func handleMessage(_ message: WebSocketMessage) async {
        switch message {
        case .binary(let data):
            if let frame = SendspinBinaryParser.parseAudioFrame(data, mode: headerMode) {
                audioEventHandler?(.audioFrame(frame))
            }
        case .text(let text):
            let receivedUs = clockSync.nowUs()
            await handleTextMessage(text, receivedUs: receivedUs)
        }
    }

    private func handleTextMessage(_ text: String, receivedUs: Int64) async {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = root["type"] as? String
        else { return }
        let payload = (root["payload"] as? [String: Any]) ?? [:]

        switch type {
        case "server/hello":
            let version = payload["version"] as? Int
            let hasDirectActiveRoles = payload["active_roles"] is [Any]
            headerMode = (version == 1 || hasDirectActiveRoles) ? .v1Legacy : .v2SendAhead
            state.serverName = (payload["name"] as? String) ?? "Music Assistant"
            state.status = .connected
            state.errorMessage = nil
            publishState()
            if version == 1 || hasDirectActiveRoles {
                await startSynchronizedSession()
            }

        case "server/activate":
            headerMode = .v2SendAhead
            await startSynchronizedSession()

        case "server/time":
            await handleServerTime(payload, receivedUs: receivedUs)

        case "group/update":
            if let ps = payload["playback_state"] as? String { state.playbackState = ps }
            if let gid = payload["group_id"] as? String { state.groupId = gid }
            if let gname = payload["group_name"] as? String { state.groupName = gname }
            publishState()

        case "server/state":
            handleServerState(payload)

        case "server/command":
            await handleServerCommand(payload)

        case "stream/start":
            handleStreamStart(payload)

        case "stream/clear":
            let fromTs = (payload["from_timestamp"] as? NSNumber)?.int64Value
            audioEventHandler?(.clearBuffer(fromServerTimestampUs: fromTs))

        case "stream/end":
            audioEventHandler?(.streamEnded)
            state.isStreamingAudio = false
            state.playbackState = "stopped"
            publishState()

        default:
            break
        }
    }

    private func startSynchronizedSession() async {
        audioEventHandler?(.volumeChanged(volume: state.volume, muted: state.muted))
        await sendClientState()

        timeSyncTask?.cancel()
        timeSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.startTimeSyncBurst()
                try? await Task.sleep(nanoseconds: 9_000_000_000)
            }
        }

        keepAliveTask?.cancel()
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                await self?.sendClientState()
            }
        }
    }

    private func startTimeSyncBurst() async {
        timeBurstRemaining = burstSize
        await sendNextTimeProbe()
    }

    private func sendNextTimeProbe() async {
        guard let conn = connection, timeBurstRemaining > 0 else { return }
        timeBurstRemaining -= 1
        let t1 = clockSync.nowUs()
        inFlightTimeProbeT1 = t1
        try? await sendJSON(
            ["type": "client/time", "payload": ["client_transmitted": t1]],
            over: conn
        )
    }

    private func handleServerTime(_ payload: [String: Any], receivedUs: Int64) async {
        guard let t1 = (payload["client_transmitted"] as? NSNumber)?.int64Value,
              let t2 = (payload["server_received"] as? NSNumber)?.int64Value,
              let t3 = (payload["server_transmitted"] as? NSNumber)?.int64Value
        else { return }
        if let expected = inFlightTimeProbeT1, expected != t1 { return }
        inFlightTimeProbeT1 = nil

        clockSync.recordProbe(t1: t1, t2: t2, t3: t3, t4: receivedUs)
        if timeBurstRemaining > 0 {
            await sendNextTimeProbe()
        } else {
            let newlySynced = clockSync.finalizeBurst()
            state.clockSynced = clockSync.isSynchronized
            state.rttMs = clockSync.lastRttMs
            publishState()
            if newlySynced {
                await sendClientState()
            }
        }
    }

    private func sendClientState() async {
        guard let conn = connection else { return }
        try? await sendJSON(
            [
                "type": "client/state",
                "payload": [
                    "player": [
                        "state": "synchronized",
                        "volume": state.volume,
                        "muted": state.muted,
                    ],
                ],
            ],
            over: conn
        )
    }

    private func handleServerState(_ payload: [String: Any]) {
        if let controller = payload["controller"] as? [String: Any] {
            if let rep = controller["repeat"] as? String { state.repeatMode = rep }
            if let shuf = controller["shuffle"] as? Bool { state.shuffle = shuf }
        }
        if let metadata = payload["metadata"] as? [String: Any] {
            let progress = metadata["progress"] as? [String: Any]
            state.metadata = SendspinMetadata(
                title: metadata["title"] as? String,
                artist: metadata["artist"] as? String,
                album: metadata["album"] as? String,
                artworkUrl: metadata["artwork_url"] as? String,
                trackProgressMs: (progress?["track_progress"] as? NSNumber)?.int64Value,
                trackDurationMs: (progress?["track_duration"] as? NSNumber)?.int64Value
            )
        }
        publishState()
    }

    private func handleServerCommand(_ payload: [String: Any]) async {
        guard let playerCmd = payload["player"] as? [String: Any],
              let command = playerCmd["command"] as? String
        else { return }
        switch command {
        case "volume":
            if let vol = playerCmd["volume"] as? Int {
                await setLocalVolume(vol)
            }
        case "mute":
            if let muted = playerCmd["mute"] as? Bool {
                await setLocalVolume(state.volume, muted: muted)
            }
        case "set_output_delay", "set_static_delay":
            if let ms = (playerCmd["delay_ms"] as? Int) ?? (playerCmd["output_delay_ms"] as? Int) {
                setBluetoothOutputDelayMs(ms)
                audioEventHandler?(.outputDelayChanged(delayMs: ms))
            }
        default:
            break
        }
    }

    private func handleStreamStart(_ payload: [String: Any]) {
        guard let playerFmt = payload["player"] as? [String: Any] else { return }
        let format = SendspinStreamFormat(
            codec: (playerFmt["codec"] as? String) ?? "pcm",
            sampleRate: (playerFmt["sample_rate"] as? Int) ?? 48_000,
            channels: (playerFmt["channels"] as? Int) ?? 2,
            bitDepth: (playerFmt["bit_depth"] as? Int) ?? 16
        )
        state.streamFormat = format
        state.isStreamingAudio = true
        state.playbackState = "playing"
        publishState()
        audioEventHandler?(.streamStarted(format))
    }

    private func sendJSON(_ obj: [String: Any], over conn: any WebSocketConnection) async throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let text = String(data: data, encoding: .utf8) else { return }
        try await conn.send(.text(text))
    }
}
