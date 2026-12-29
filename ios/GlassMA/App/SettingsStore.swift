import Foundation
import GlassMACore
import Security

struct GlassMASettings: Equatable, Sendable {
    var serverURL: String = ""
    var authToken: String = ""
    /// Overrides the automatically chosen Sendspin address when set.
    var sendspinURL: String = ""
    var sendspinClientId: String = ""
    var playerName: String = Self.defaultPlayerName
    var selectedPlayerId: String?
    var autoConnectSendspin: Bool = true
    var autoPauseOnDisconnect: Bool = true
    var voiceFeedbackEnabled: Bool = true
    var announceTrackChanges: Bool = false
    var bluetoothSyncDelayMs: Int = 180

    static let defaultPlayerName = "Glasses"

    var isSignedIn: Bool { !serverURL.isEmpty && !authToken.isEmpty }
}

@MainActor
final class SettingsStore {
    private let defaults: UserDefaults
    private let keychainService = "ie.ianduffy.glassma.auth"
    private let keychainAccount = "music_assistant_token"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> GlassMASettings {
        let clientId = ensureClientId()
        let serverURL = defaults.string(forKey: "server_url") ?? ""
        var sendspinURL = defaults.string(forKey: "sendspin_url") ?? ""
        // Versions up to 0.1 always stored the derived address; treat that as "automatic".
        if sendspinURL == MaURLHelper.deriveSendspinURL(from: serverURL) { sendspinURL = "" }
        return GlassMASettings(
            serverURL: serverURL,
            authToken: readKeychainToken() ?? "",
            sendspinURL: sendspinURL,
            sendspinClientId: clientId,
            playerName: defaults.string(forKey: "player_name") ?? GlassMASettings.defaultPlayerName,
            selectedPlayerId: defaults.string(forKey: "selected_player_id"),
            autoConnectSendspin: defaults.object(forKey: "auto_connect_sendspin") as? Bool ?? true,
            autoPauseOnDisconnect: defaults.object(forKey: "auto_pause_on_disconnect") as? Bool ?? true,
            voiceFeedbackEnabled: defaults.object(forKey: "voice_feedback_enabled") as? Bool ?? true,
            announceTrackChanges: defaults.object(forKey: "announce_track_changes") as? Bool ?? false,
            bluetoothSyncDelayMs: defaults.object(forKey: "bluetooth_sync_delay_ms") as? Int ?? 180
        )
    }

    func save(_ settings: GlassMASettings) {
        defaults.set(settings.serverURL, forKey: "server_url")
        defaults.set(settings.sendspinURL, forKey: "sendspin_url")
        defaults.set(settings.sendspinClientId, forKey: "sendspin_client_id")
        defaults.set(settings.playerName, forKey: "player_name")
        if let pid = settings.selectedPlayerId {
            defaults.set(pid, forKey: "selected_player_id")
        } else {
            defaults.removeObject(forKey: "selected_player_id")
        }
        defaults.set(settings.autoConnectSendspin, forKey: "auto_connect_sendspin")
        defaults.set(settings.autoPauseOnDisconnect, forKey: "auto_pause_on_disconnect")
        defaults.set(settings.voiceFeedbackEnabled, forKey: "voice_feedback_enabled")
        defaults.set(settings.announceTrackChanges, forKey: "announce_track_changes")
        defaults.set(settings.bluetoothSyncDelayMs, forKey: "bluetooth_sync_delay_ms")
        writeKeychainToken(settings.authToken)
    }

    private func ensureClientId() -> String {
        if let existing = defaults.string(forKey: "sendspin_client_id"), !existing.isEmpty {
            return existing
        }
        let generated = "glassma-rayban-\(UUID().uuidString.prefix(8).lowercased())"
        defaults.set(generated, forKey: "sendspin_client_id")
        return generated
    }

    private func readKeychainToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func writeKeychainToken(_ token: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        guard !token.isEmpty, let data = token.data(using: .utf8) else { return }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}
