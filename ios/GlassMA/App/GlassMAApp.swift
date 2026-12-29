import MWDATCore
import SwiftUI

@main
struct GlassMAApp: App {
    @State private var coordinator: GlassMACoordinator

    init() {
        var configError: String?
        do {
            try Wearables.configure()
        } catch {
            configError = "Wearables.configure() failed: \(error.localizedDescription)"
            #if DEBUG
            NSLog("[GlassMA] \(configError ?? "")")
            #endif
        }
        let coord = GlassMACoordinator()
        if let configError {
            coord.wearables.lastError = configError
        }
        self._coordinator = State(wrappedValue: coord)
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(coordinator: coordinator)
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    coordinator.wearables.handleIncomingURL(url)
                }
        }
    }
}
