import Foundation

public enum VoiceCommand: Equatable, Sendable {
    case play
    case pause
    case stop
    case nextTrack
    case previousTrack
    case volumeUp
    case volumeDown
    case setVolume(Int)
    case mute
    case unmute
    case setShuffle(Bool)
    case setRepeat(String)
    case whatsPlaying
    case transferTo(String)
    case groupWith(String)
    case ungroup
    case playQuery(query: String, targetRoom: String?, radioMode: Bool)
    case unknown(String)
}

/// Parses natural spoken utterances captured from Meta Ray-Ban Gen 2 microphones
/// into structured Music Assistant commands.
public enum VoiceCommandParser {
    private static let roomKeywords: [String] = [
        "glasses", "ray-ban", "rayban", "ray ban", "living", "kitchen", "bedroom",
        "office", "study", "bathroom", "garage", "patio", "garden", "hall", "dining",
        "lounge", "den", "studio", "speaker", "sonos", "homepod", "shield", "tv",
        "everywhere", "house", "downstairs", "upstairs",
    ]

    public static func parse(_ rawTranscript: String) -> VoiceCommand {
        let cleaned = rawTranscript
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[.!?,]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else { return .unknown(rawTranscript) }
        let lower = cleaned.lowercased()

        switch lower {
        case "play", "resume", "resume music", "continue", "unpause":
            return .play
        case "pause", "pause music", "hold on":
            return .pause
        case "stop", "stop music", "stop playing":
            return .stop
        case "next", "next song", "next track", "skip", "skip track", "skip song":
            return .nextTrack
        case "previous", "previous song", "previous track", "go back", "back", "last song":
            return .previousTrack
        case "volume up", "louder", "turn it up", "turn up", "turn up the volume", "increase volume":
            return .volumeUp
        case "volume down", "quieter", "softer", "turn it down", "turn down", "turn down the volume", "decrease volume":
            return .volumeDown
        case "mute", "mute audio", "mute music", "silence":
            return .mute
        case "unmute", "unmute audio", "unmute music":
            return .unmute
        case "shuffle", "shuffle on", "turn on shuffle", "enable shuffle":
            return .setShuffle(true)
        case "shuffle off", "turn off shuffle", "disable shuffle", "unshuffle":
            return .setShuffle(false)
        case "repeat", "repeat all", "repeat on", "turn on repeat":
            return .setRepeat("all")
        case "repeat one", "repeat track", "repeat song":
            return .setRepeat("one")
        case "repeat off", "turn off repeat", "disable repeat":
            return .setRepeat("off")
        case "ungroup", "unsync", "leave group", "disconnect group":
            return .ungroup
        default:
            break
        }

        if lower.hasPrefix("what's playing")
            || lower.hasPrefix("whats playing")
            || lower.hasPrefix("what is playing")
            || lower.hasPrefix("what song")
            || lower.hasPrefix("what track")
            || lower.hasPrefix("who sings")
            || lower.hasPrefix("who is this")
            || lower == "now playing"
        {
            return .whatsPlaying
        }

        if let pctStr = firstCapture(in: cleaned, pattern: #"(?i)(?:set\s+)?volume\s+(?:to\s+)?(\d{1,3})\s*%?"#),
           let pct = Int(pctStr)
        {
            return .setVolume(min(max(pct, 0), 100))
        }

        if matches(cleaned, pattern: #"(?i)^(?:play|move|switch|transfer)\s+(?:music\s+|audio\s+)?(?:on|to)\s+(?:my\s+)?(?:glasses|ray[- ]?bans?)$"#) {
            return .transferTo("glasses")
        }

        if let room = firstCapture(
            in: cleaned,
            pattern: #"(?i)^(?:transfer|move|switch|send|hand\s*off)\s+(?:the\s+)?(?:music|playback|audio|queue|sound)?\s*(?:to|on)\s+(?:the\s+)?(.+)$"#
        ) {
            return .transferTo(room)
        }

        if let room = firstCapture(
            in: cleaned,
            pattern: #"(?i)^(?:group|sync|join|pair)\s+(?:with\s+|to\s+)?(?:the\s+)?(.+)$"#
        ) {
            return .groupWith(room)
        }

        let playPrefixes = ["play ", "put on ", "listen to ", "queue "]
        if let prefix = playPrefixes.first(where: { lower.hasPrefix($0) }) {
            var body = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { return .play }

            var targetRoom: String?
            if let (candidateQuery, candidateRoom) = twoCaptures(
                in: body,
                pattern: #"(?i)^(.+?)\s+(?:in|on)\s+(?:the\s+)?([a-z0-9][a-z0-9\s'-]{1,40})$"#
            ), looksLikeRoomOrTarget(candidateRoom), !candidateQuery.isEmpty {
                body = candidateQuery
                targetRoom = candidateRoom
            }

            var radioMode = false
            if body.lowercased().hasSuffix(" radio") {
                radioMode = true
                body = String(body.dropLast(" radio".count)).trimmingCharacters(in: .whitespaces)
            } else if body.lowercased().hasPrefix("radio ") {
                radioMode = true
                body = String(body.dropFirst("radio ".count)).trimmingCharacters(in: .whitespaces)
            }

            body = body.replacingOccurrences(
                of: #"(?i)^(?:some|the song|the track|the album|the playlist|music by|songs by)\s+"#,
                with: "",
                options: .regularExpression
            ).trimmingCharacters(in: .whitespaces)

            if !body.isEmpty {
                return .playQuery(query: body, targetRoom: targetRoom, radioMode: radioMode)
            }
        }

        return .unknown(cleaned)
    }

    private static func looksLikeRoomOrTarget(_ candidate: String) -> Bool {
        let lower = candidate.lowercased()
        return roomKeywords.contains(where: { lower.contains($0) })
    }

    private static func matches(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespaces)
    }

    private static func twoCaptures(in text: String, pattern: String) -> (String, String)? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text)
        else { return nil }
        return (
            String(text[r1]).trimmingCharacters(in: .whitespaces),
            String(text[r2]).trimmingCharacters(in: .whitespaces)
        )
    }
}
