import SwiftUI

@main
struct GlassMAApp: App {
    /// Nil while hosting unit tests, which bring their own glasses manager.
    @State private var coordinator = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        ? GlassMACoordinator() : nil
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            if let coordinator {
                RootView(coordinator: coordinator)
                    .onOpenURL { coordinator.glasses.handleIncomingURL($0) }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { coordinator.resumeConnections() }
                    }
            }
        }
    }
}
