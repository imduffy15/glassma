import GlassesKit
import SwiftUI

extension GlassesManager {
    var statusLabel: String {
        switch setupStep {
        case .ready: "Connected"
        case .pair: "Not paired"
        case .waitForMetaAI, .connecting: "Connecting…"
        case .connectGlasses: "Not connected"
        default: "Needs attention"
        }
    }
}

struct GlassesSettingsView: View {
    @Bindable var coordinator: GlassMACoordinator
    @State private var confirmsUnpair = false
    @State private var showsSetup = false

    private var glasses: GlassesManager { coordinator.glasses }

    var body: some View {
        List {
            Section {
                LabeledContent("Status", value: glasses.statusLabel)
                LabeledContent("Audio", value: coordinator.audioStatus.activeRouteName)
                if glasses.isActive {
                    Button("Disconnect") { glasses.disconnectGlasses() }
                }
                if glasses.setupStep != .ready {
                    Button(glasses.isPaired ? "Fix Connection" : "Set Up Glasses") { showsSetup = true }
                }
            } footer: {
                if let error = glasses.lastError { Text(error).foregroundStyle(.red) }
            }

            if glasses.devices.count > 1 {
                Section("Use") {
                    Picker("Use", selection: Binding(
                        get: { glasses.selectedDeviceId },
                        set: { glasses.selectedDeviceId = $0 }
                    )) {
                        ForEach(glasses.devices) { Text($0.name).tag(Optional($0.identifier)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }

            if glasses.isPaired {
                Section {
                    Button("Unpair", role: .destructive) { confirmsUnpair = true }
                        .confirmationDialog("Unpair your glasses?", isPresented: $confirmsUnpair, titleVisibility: .visible) {
                            Button("Unpair", role: .destructive) { Task { await glasses.unregisterFromMetaAI() } }
                        }
                }
            }
        }
        .sheet(isPresented: $showsSetup) { GlassesSetupSheet(glasses: glasses) }
        .navigationTitle("Glasses")
        .navigationBarTitleDisplayMode(.inline)
    }
}
