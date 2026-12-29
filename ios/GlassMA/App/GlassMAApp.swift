import MWDATCore
import SwiftUI

@main
struct GlassMAApp: App {
    @State private var coordinator: GlassMACoordinator

    init() {
        do {
            try Wearables.configure()
        } catch {
            #if DEBUG
            NSLog("[GlassMA] Wearables.configure() failed: \(error)")
            #endif
        }
        self._coordinator = State(wrappedValue: GlassMACoordinator())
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
