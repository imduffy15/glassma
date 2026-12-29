import GlassesKit
import SwiftUI

/// GlassMA's words around the shared glasses setup.
struct GlassesSetup: View {
    let glasses: GlassesManager
    let onDone: () -> Void

    var body: some View {
        GlassesSetupView(
            glasses: glasses,
            text: .init(
                appName: "GlassMA",
                voiceExample: "play some jazz",
                readyMessage: "Tap the temple to play or pause. Swipe to skip. Press the capture button to speak."
            ),
            onDone: onDone
        )
    }
}

struct GlassesSetupSheet: View {
    let glasses: GlassesManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GlassesSetup(glasses: glasses) { dismiss() }
            .presentationDragIndicator(.visible)
    }
}
