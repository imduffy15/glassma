#if MOCK_DEVICE
import GlassesKit
import GlassesKitMock
import SwiftUI

/// Drives Meta's MockDeviceKit. Only in the "GlassMA Dev" target.
struct SimulatorView: View {
    let coordinator: GlassMACoordinator
    @State private var speech = "play Daft Punk"
    @Bindable private var simulated = SimulatedGlasses.shared

    var body: some View {
        List {
            Section {
                if simulated.isPresent {
                    Toggle("Worn", isOn: $simulated.isWorn)
                    Button("Remove Glasses", role: .destructive) { Task { await simulated.remove() } }
                } else {
                    Button("Add Glasses") { simulated.add() }
                }
                Toggle("Companion Outdated", isOn: $simulated.needsCompanionUpdate)
                Toggle("Firmware Outdated", isOn: $simulated.needsFirmwareUpdate)
                    .disabled(simulated.isPresent)
            } footer: {
                if let problem = simulated.problem { Text(problem) }
            }
            if simulated.isPresent {
                Section("Gestures") {
                    Button("Tap") { simulated.perform(.tap) }
                    Button("Swipe Forward") { simulated.perform(.swipe(.forward)) }
                    Button("Swipe Back") { simulated.perform(.swipe(.back)) }
                    Button("“Hey Meta, start GlassMA”") { simulated.perform(.launchedByVoice) }
                }
            }
            Section("Voice") {
                TextField("Phrase", text: $speech)
                if simulated.isPresent {
                    Button("Speak Through Glasses") {
                        coordinator.glasses.startVoiceListening()
                        simulated.perform(.transcript(speech, isFinal: true))
                    }
                }
                Button("Run Without Glasses") { coordinator.executeVoiceTranscript(speech) }
            }
        }
        .navigationTitle("Simulated Glasses")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
