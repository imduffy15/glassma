import Foundation

public enum MaConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case authenticating
    case connected(MaServerInfo)
    /// The connection dropped, or the server isn't reachable yet; retrying automatically.
    case reconnecting(reason: String)
    case error(message: String, authRequired: Bool)
}

public struct MaServerInfo: Codable, Equatable, Sendable {
    public let serverId: String
    public let serverVersion: String
    public let schemaVersion: Int
    public let minSupportedSchemaVersion: Int
    public let baseUrl: String
    public let name: String

    enum CodingKeys: String, CodingKey {
        case serverId = "server_id"
        case serverVersion = "server_version"
        case schemaVersion = "schema_version"
        case minSupportedSchemaVersion = "min_supported_schema_version"
        case baseUrl = "base_url"
        case name
    }

    public init(
        serverId: String = "",
        serverVersion: String = "",
        schemaVersion: Int = 0,
        minSupportedSchemaVersion: Int = 0,
        baseUrl: String = "",
        name: String = "Music Assistant"
    ) {
        self.serverId = serverId
        self.serverVersion = serverVersion
        self.schemaVersion = schemaVersion
        self.minSupportedSchemaVersion = minSupportedSchemaVersion
        self.baseUrl = baseUrl
        self.name = name
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverId = (try? c.decode(String.self, forKey: .serverId)) ?? ""
        serverVersion = (try? c.decode(String.self, forKey: .serverVersion)) ?? ""
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 0
        minSupportedSchemaVersion = (try? c.decode(Int.self, forKey: .minSupportedSchemaVersion)) ?? 0
        baseUrl = (try? c.decode(String.self, forKey: .baseUrl)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? "Music Assistant"
    }
}

public struct MaImage: Codable, Equatable, Sendable {
    public let type: String
    public let path: String
    public let provider: String
    public let remotelyAccessible: Bool
    public let proxyId: String?

    enum CodingKeys: String, CodingKey {
        case type, path, provider
        case remotelyAccessible = "remotely_accessible"
        case proxyId = "proxy_id"
    }

    public init(
        type: String = "thumb",
        path: String = "",
        provider: String = "",
        remotelyAccessible: Bool = false,
        proxyId: String? = nil
    ) {
        self.type = type
        self.path = path
        self.provider = provider
        self.remotelyAccessible = remotelyAccessible
        self.proxyId = proxyId
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "thumb"
        path = (try? c.decode(String.self, forKey: .path)) ?? ""
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        remotelyAccessible = (try? c.decode(Bool.self, forKey: .remotelyAccessible)) ?? false
        proxyId = try? c.decodeIfPresent(String.self, forKey: .proxyId)
    }
}

public struct MaMediaMetadata: Codable, Equatable, Sendable {
    public let images: [MaImage]?
    public let description: String?
}

public struct MaArtistRef: Codable, Equatable, Sendable {
    public let itemId: String
    public let name: String
    public let uri: String?

    enum CodingKeys: String, CodingKey {
        case itemId = "item_id"
        case name, uri
    }

    public init(itemId: String = "", name: String = "", uri: String? = nil) {
        self.itemId = itemId
        self.name = name
        self.uri = uri
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = (try? c.decode(String.self, forKey: .itemId)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        uri = try? c.decodeIfPresent(String.self, forKey: .uri)
    }
}

public struct MaAlbumRef: Codable, Equatable, Sendable {
    public let itemId: String
    public let name: String
    public let uri: String?
    public let image: MaImage?

    enum CodingKeys: String, CodingKey {
        case itemId = "item_id"
        case name, uri, image
    }

    public init(itemId: String = "", name: String = "", uri: String? = nil, image: MaImage? = nil) {
        self.itemId = itemId
        self.name = name
        self.uri = uri
        self.image = image
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = (try? c.decode(String.self, forKey: .itemId)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        uri = try? c.decodeIfPresent(String.self, forKey: .uri)
        image = try? c.decodeIfPresent(MaImage.self, forKey: .image)
    }
}

public struct MaMediaItem: Codable, Equatable, Identifiable, Sendable {
    public let itemId: String
    public let provider: String
    public let name: String
    public let mediaType: String
    public let uri: String
    public let duration: Int
    public let artists: [MaArtistRef]
    public let album: MaAlbumRef?
    public let image: MaImage?
    public let metadata: MaMediaMetadata?

    public var id: String { "\(provider):\(mediaType):\(itemId):\(uri)" }

    public var artistDisplay: String {
        let names = artists.map(\.name).filter { !$0.isEmpty }
        if !names.isEmpty { return names.joined(separator: ", ") }
        if let albumName = album?.name, !albumName.isEmpty { return albumName }
        return mediaType
    }

    public var primaryImage: MaImage? {
        image
            ?? metadata?.images?.first(where: { $0.type == "thumb" })
            ?? metadata?.images?.first
            ?? album?.image
    }

    enum CodingKeys: String, CodingKey {
        case itemId = "item_id"
        case provider, name
        case mediaType = "media_type"
        case uri, duration, artists, album, image, metadata
    }

    public init(
        itemId: String = "",
        provider: String = "",
        name: String = "",
        mediaType: String = "track",
        uri: String = "",
        duration: Int = 0,
        artists: [MaArtistRef] = [],
        album: MaAlbumRef? = nil,
        image: MaImage? = nil,
        metadata: MaMediaMetadata? = nil
    ) {
        self.itemId = itemId
        self.provider = provider
        self.name = name
        self.mediaType = mediaType
        self.uri = uri
        self.duration = duration
        self.artists = artists
        self.album = album
        self.image = image
        self.metadata = metadata
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemId = (try? c.decode(String.self, forKey: .itemId)) ?? ""
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        mediaType = (try? c.decode(String.self, forKey: .mediaType)) ?? "track"
        uri = (try? c.decode(String.self, forKey: .uri)) ?? ""
        duration = (try? c.decode(Int.self, forKey: .duration)) ?? 0
        artists = (try? c.decode([MaArtistRef].self, forKey: .artists)) ?? []
        album = try? c.decodeIfPresent(MaAlbumRef.self, forKey: .album)
        image = try? c.decodeIfPresent(MaImage.self, forKey: .image)
        metadata = try? c.decodeIfPresent(MaMediaMetadata.self, forKey: .metadata)
    }
}

public struct MaPlayerMedia: Codable, Equatable, Sendable {
    public let uri: String
    public let mediaType: String
    public let title: String?
    public let artist: String?
    public let album: String?
    public let imageUrl: String?
    public let duration: Int?
    public let queueId: String?
    public let queueItemId: String?

    enum CodingKeys: String, CodingKey {
        case uri
        case mediaType = "media_type"
        case title, artist, album
        case imageUrl = "image_url"
        case duration
        case queueId = "queue_id"
        case queueItemId = "queue_item_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uri = (try? c.decode(String.self, forKey: .uri)) ?? ""
        mediaType = (try? c.decode(String.self, forKey: .mediaType)) ?? "track"
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        artist = try? c.decodeIfPresent(String.self, forKey: .artist)
        album = try? c.decodeIfPresent(String.self, forKey: .album)
        imageUrl = try? c.decodeIfPresent(String.self, forKey: .imageUrl)
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        queueId = try? c.decodeIfPresent(String.self, forKey: .queueId)
        queueItemId = try? c.decodeIfPresent(String.self, forKey: .queueItemId)
    }
}

public struct MaPlayer: Codable, Equatable, Identifiable, Sendable {
    public let playerId: String
    public let provider: String
    public let type: String
    public let name: String
    public let available: Bool
    public let powered: Bool
    public let state: String
    public let playbackState: String?
    public let volumeLevel: Int?
    public let volumeMuted: Bool?
    public let elapsedTime: Double?
    public let activeSource: String?
    public let syncedTo: String?
    public let groupMembers: [String]
    public let currentMedia: MaPlayerMedia?
    public let enabled: Bool

    public var id: String { playerId }
    public var effectiveState: String { (playbackState ?? state).lowercased() }
    public var isPlaying: Bool { effectiveState == "playing" }
    public var isPaused: Bool { effectiveState == "paused" }

    enum CodingKeys: String, CodingKey {
        case playerId = "player_id"
        case provider, type, name, available, powered, state
        case playbackState = "playback_state"
        case volumeLevel = "volume_level"
        case volumeMuted = "volume_muted"
        case elapsedTime = "elapsed_time"
        case activeSource = "active_source"
        case syncedTo = "synced_to"
        case groupMembers = "group_members"
        case groupChilds = "group_childs"
        case currentMedia = "current_media"
        case enabled
    }

    public init(
        playerId: String,
        provider: String = "",
        type: String = "player",
        name: String = "",
        available: Bool = false,
        powered: Bool = false,
        state: String = "idle",
        playbackState: String? = nil,
        volumeLevel: Int? = nil,
        volumeMuted: Bool? = nil,
        elapsedTime: Double? = nil,
        activeSource: String? = nil,
        syncedTo: String? = nil,
        groupMembers: [String] = [],
        currentMedia: MaPlayerMedia? = nil,
        enabled: Bool = true
    ) {
        self.playerId = playerId
        self.provider = provider
        self.type = type
        self.name = name
        self.available = available
        self.powered = powered
        self.state = state
        self.playbackState = playbackState
        self.volumeLevel = volumeLevel
        self.volumeMuted = volumeMuted
        self.elapsedTime = elapsedTime
        self.activeSource = activeSource
        self.syncedTo = syncedTo
        self.groupMembers = groupMembers
        self.currentMedia = currentMedia
        self.enabled = enabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playerId = (try? c.decode(String.self, forKey: .playerId)) ?? ""
        provider = (try? c.decode(String.self, forKey: .provider)) ?? ""
        type = (try? c.decode(String.self, forKey: .type)) ?? "player"
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        available = (try? c.decode(Bool.self, forKey: .available)) ?? false
        powered = (try? c.decode(Bool.self, forKey: .powered)) ?? false
        state = (try? c.decode(String.self, forKey: .state)) ?? "idle"
        playbackState = try? c.decodeIfPresent(String.self, forKey: .playbackState)
        volumeLevel = try? c.decodeIfPresent(Int.self, forKey: .volumeLevel)
        volumeMuted = try? c.decodeIfPresent(Bool.self, forKey: .volumeMuted)
        elapsedTime = try? c.decodeIfPresent(Double.self, forKey: .elapsedTime)
        activeSource = try? c.decodeIfPresent(String.self, forKey: .activeSource)
        syncedTo = try? c.decodeIfPresent(String.self, forKey: .syncedTo)
        let members = (try? c.decode([String].self, forKey: .groupMembers)) ?? []
        let childs = (try? c.decode([String].self, forKey: .groupChilds)) ?? []
        groupMembers = members.isEmpty ? childs : members
        currentMedia = try? c.decodeIfPresent(MaPlayerMedia.self, forKey: .currentMedia)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(playerId, forKey: .playerId)
        try c.encode(provider, forKey: .provider)
        try c.encode(type, forKey: .type)
        try c.encode(name, forKey: .name)
        try c.encode(available, forKey: .available)
        try c.encode(powered, forKey: .powered)
        try c.encode(state, forKey: .state)
        try c.encodeIfPresent(playbackState, forKey: .playbackState)
        try c.encodeIfPresent(volumeLevel, forKey: .volumeLevel)
        try c.encodeIfPresent(volumeMuted, forKey: .volumeMuted)
        try c.encodeIfPresent(elapsedTime, forKey: .elapsedTime)
        try c.encodeIfPresent(activeSource, forKey: .activeSource)
        try c.encodeIfPresent(syncedTo, forKey: .syncedTo)
        try c.encode(groupMembers, forKey: .groupMembers)
        try c.encodeIfPresent(currentMedia, forKey: .currentMedia)
        try c.encode(enabled, forKey: .enabled)
    }
}

public struct MaQueueItem: Codable, Equatable, Sendable {
    public let queueId: String
    public let queueItemId: String
    public let name: String
    public let duration: Int?
    public let mediaItem: MaMediaItem?
    public let image: MaImage?

    enum CodingKeys: String, CodingKey {
        case queueId = "queue_id"
        case queueItemId = "queue_item_id"
        case name, duration
        case mediaItem = "media_item"
        case image
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queueId = (try? c.decode(String.self, forKey: .queueId)) ?? ""
        queueItemId = (try? c.decode(String.self, forKey: .queueItemId)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        duration = try? c.decodeIfPresent(Int.self, forKey: .duration)
        mediaItem = try? c.decodeIfPresent(MaMediaItem.self, forKey: .mediaItem)
        image = try? c.decodeIfPresent(MaImage.self, forKey: .image)
    }
}

public struct MaPlayerQueue: Codable, Equatable, Sendable {
    public let queueId: String
    public let active: Bool
    public let displayName: String
    public let available: Bool
    public let items: Int
    public let shuffleEnabled: Bool
    public let repeatMode: String
    public let state: String
    public var elapsedTime: Double
    public let currentIndex: Int?
    public let currentItem: MaQueueItem?
    public let nextItem: MaQueueItem?

    enum CodingKeys: String, CodingKey {
        case queueId = "queue_id"
        case active
        case displayName = "display_name"
        case available, items
        case shuffleEnabled = "shuffle_enabled"
        case repeatMode = "repeat_mode"
        case state
        case elapsedTime = "elapsed_time"
        case currentIndex = "current_index"
        case currentItem = "current_item"
        case nextItem = "next_item"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        queueId = (try? c.decode(String.self, forKey: .queueId)) ?? ""
        active = (try? c.decode(Bool.self, forKey: .active)) ?? false
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? ""
        available = (try? c.decode(Bool.self, forKey: .available)) ?? false
        items = (try? c.decode(Int.self, forKey: .items)) ?? 0
        shuffleEnabled = (try? c.decode(Bool.self, forKey: .shuffleEnabled)) ?? false
        repeatMode = (try? c.decode(String.self, forKey: .repeatMode)) ?? "off"
        state = (try? c.decode(String.self, forKey: .state)) ?? "idle"
        elapsedTime = (try? c.decode(Double.self, forKey: .elapsedTime)) ?? 0
        currentIndex = try? c.decodeIfPresent(Int.self, forKey: .currentIndex)
        currentItem = try? c.decodeIfPresent(MaQueueItem.self, forKey: .currentItem)
        nextItem = try? c.decodeIfPresent(MaQueueItem.self, forKey: .nextItem)
    }
}

public struct MaSearchResults: Codable, Equatable, Sendable {
    public let artists: [MaMediaItem]
    public let albums: [MaMediaItem]
    public let tracks: [MaMediaItem]
    public let playlists: [MaMediaItem]
    public let radio: [MaMediaItem]
    public let podcasts: [MaMediaItem]
    public let audiobooks: [MaMediaItem]

    public init(
        artists: [MaMediaItem] = [],
        albums: [MaMediaItem] = [],
        tracks: [MaMediaItem] = [],
        playlists: [MaMediaItem] = [],
        radio: [MaMediaItem] = [],
        podcasts: [MaMediaItem] = [],
        audiobooks: [MaMediaItem] = []
    ) {
        self.artists = artists
        self.albums = albums
        self.tracks = tracks
        self.playlists = playlists
        self.radio = radio
        self.podcasts = podcasts
        self.audiobooks = audiobooks
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        artists = (try? c.decode([MaMediaItem].self, forKey: .artists)) ?? []
        albums = (try? c.decode([MaMediaItem].self, forKey: .albums)) ?? []
        tracks = (try? c.decode([MaMediaItem].self, forKey: .tracks)) ?? []
        playlists = (try? c.decode([MaMediaItem].self, forKey: .playlists)) ?? []
        radio = (try? c.decode([MaMediaItem].self, forKey: .radio)) ?? []
        podcasts = (try? c.decode([MaMediaItem].self, forKey: .podcasts)) ?? []
        audiobooks = (try? c.decode([MaMediaItem].self, forKey: .audiobooks)) ?? []
    }

    public func bestMatch() -> MaMediaItem? {
        tracks.first ?? playlists.first ?? albums.first ?? artists.first ?? radio.first ?? podcasts.first ?? audiobooks.first
    }

    public func allItems() -> [MaMediaItem] {
        tracks + playlists + albums + artists + radio + podcasts + audiobooks
    }
}

public enum MaLibraryCategory: String, CaseIterable, Identifiable, Sendable {
    case playlists = "Playlists"
    case tracks = "Tracks"
    case albums = "Albums"
    case artists = "Artists"
    case radio = "Radio"

    public var id: String { rawValue }

    public var command: String {
        switch self {
        case .playlists: "music/playlists/library_items"
        case .tracks: "music/tracks/library_items"
        case .albums: "music/albums/library_items"
        case .artists: "music/artists/library_items"
        case .radio: "music/radios/library_items"
        }
    }
}

public struct MaNowPlaying: Equatable, Sendable {
    public let playerId: String
    public let playerName: String
    public let title: String
    public let artist: String
    public let album: String
    public let artworkUrl: String?
    public let isPlaying: Bool
    public let volume: Int
    public let muted: Bool
    public let elapsedSeconds: Double
    public let durationSeconds: Int
    public let shuffleEnabled: Bool
    public let repeatMode: String
    public let queueId: String

    public init(
        playerId: String,
        playerName: String,
        title: String,
        artist: String,
        album: String,
        artworkUrl: String?,
        isPlaying: Bool,
        volume: Int,
        muted: Bool,
        elapsedSeconds: Double,
        durationSeconds: Int,
        shuffleEnabled: Bool,
        repeatMode: String,
        queueId: String
    ) {
        self.playerId = playerId
        self.playerName = playerName
        self.title = title
        self.artist = artist
        self.album = album
        self.artworkUrl = artworkUrl
        self.isPlaying = isPlaying
        self.volume = volume
        self.muted = muted
        self.elapsedSeconds = elapsedSeconds
        self.durationSeconds = durationSeconds
        self.shuffleEnabled = shuffleEnabled
        self.repeatMode = repeatMode
        self.queueId = queueId
    }
}

public enum MaURLHelper {
    public static func normalizeHTTPURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        for scheme in ["http://", "https://"] where trimmed.lowercased().hasPrefix(scheme) {
            return scheme + trimmed.dropFirst(scheme.count)
        }
        return "http://\(trimmed)"
    }

    /// Addresses to try for what the user typed: as given, or with the usual scheme and port filled in.
    /// Only hosts on the local network are tried without encryption, since a sign-in follows;
    /// anywhere else the user has to type `http://` to accept that.
    public static func candidateURLs(for input: String) -> [String] {
        let typed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }
        if typed.contains("://") {
            let url = normalizeHTTPURL(typed)
            return URLComponents(string: url)?.scheme == String(typed.prefix { $0 != ":" }).lowercased() ? [url] : []
        }
        let plain = normalizeHTTPURL(typed)
        let secure = "https://" + plain.dropFirst("http://".count)
        guard let components = URLComponents(string: plain), let host = components.host, isLocalHost(host) else {
            return [secure]
        }
        return components.port == nil ? [secure, plain + ":8095"] : [secure, plain]
    }

    /// The address a server announces over Bonjour, or nil if it shouldn't be offered. Anyone on the network
    /// can announce anything, so addresses that hide where they lead, or would send a sign-in across the
    /// internet unencrypted, are refused.
    public static func announcedURL(_ raw: String) -> String? {
        guard raw.contains("://"), raw.allSatisfy(\.isASCII), let url = candidateURLs(for: raw).first,
              let parts = URLComponents(string: url), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.scheme == "https" || isLocalHost(host)
        else { return nil }
        return url
    }

    /// True for names and addresses that only exist on the user's own network. Anything unusual counts as
    /// public: resolvers also read `134744072`, `0x8.8.8.8` and `010.8.8.8` as addresses, and some Unicode as dots.
    public static func isLocalHost(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.contains(":") {
            let first = host.prefix { $0 != ":" }
            return host == "::1" || first.count == 4 && ["fe8", "fe9", "fea", "feb", "fc", "fd"].contains { first.hasPrefix($0) }
        }
        guard host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }) else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last, !last.isEmpty else { return false }
        if last.allSatisfy(\.isNumber) || last.hasPrefix("0x") {
            let octets = labels.compactMap { label in UInt8(label).flatMap { String($0) == label ? $0 : nil } }
            guard labels.count == 4, octets.count == 4 else { return false }
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31): return true
            default: return false
            }
        }
        return labels.count == 1 || [".local", ".lan", ".home.arpa", ".internal"].contains { host.hasSuffix($0) }
    }

    public static func webSocketURL(from serverURL: String) -> String {
        let base = normalizeHTTPURL(serverURL)
        let ws: String
        if base.hasPrefix("https://") {
            ws = "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            ws = "ws://" + base.dropFirst("http://".count)
        } else {
            ws = base
        }
        return ws.hasSuffix("/ws") ? ws : "\(ws)/ws"
    }

    /// Address of the standalone Sendspin port, for servers without the `/sendspin` proxy.
    public static func deriveSendspinURL(from serverURL: String) -> String? {
        guard let host = URLComponents(string: normalizeHTTPURL(serverURL))?.host, !host.isEmpty else { return nil }
        return "ws://\(host):8927/sendspin"
    }

    public static func resolveImageURL(
        image: MaImage?,
        serverBaseURL: String,
        schemaVersion: Int,
        size: Int = 512
    ) -> String? {
        guard let image, !image.path.isEmpty else { return nil }
        if image.remotelyAccessible { return image.path }
        let base = normalizeHTTPURL(serverBaseURL)
        guard !base.isEmpty else { return nil }
        if schemaVersion >= 31, let proxyId = image.proxyId, !proxyId.isEmpty {
            return "\(base)/imageproxy/\(proxyId)?size=\(size)"
        }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":/?#[]@!$&'()*+,;=")
        let once = image.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? image.path
        let twice = once.addingPercentEncoding(withAllowedCharacters: allowed) ?? once
        return "\(base)/imageproxy?path=\(twice)&provider=\(image.provider)&size=\(size)"
    }
}
