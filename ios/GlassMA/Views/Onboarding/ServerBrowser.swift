import Foundation
import Network
import Observation

struct DiscoveredServer: Identifiable, Equatable {
    let id: String
    let name: String
    let url: String
}

/// Finds Music Assistant servers announcing `_mass._tcp` on the local network.
@Observable
@MainActor
final class ServerBrowser {
    private(set) var servers: [DiscoveredServer] = []
    /// The user turned down Local Network access, or Bonjour isn't available.
    private(set) var isBlocked = false
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_mass._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap(Self.server(from:)).sorted { $0.name < $1.name }
            Task { @MainActor [weak self] in self?.servers = found }
        }
        browser.stateUpdateHandler = { [weak self] state in
            let blocked: Bool
            switch state {
            case .waiting, .failed: blocked = true
            default: blocked = false
            }
            Task { @MainActor [weak self] in self?.isBlocked = blocked }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    /// The server publishes its own address in the TXT record, so there is no need to resolve it.
    private nonisolated static func server(from result: NWBrowser.Result) -> DiscoveredServer? {
        guard case .bonjour(let txt) = result.metadata, let url = txt["base_url"], !url.isEmpty else { return nil }
        return DiscoveredServer(id: txt["server_id"] ?? url, name: txt["name"] ?? "Music Assistant", url: url)
    }
}
