import SwiftUI

struct RootView: View {
    @Bindable var coordinator: GlassMACoordinator

    var body: some View {
        Group {
            if coordinator.showsOnboarding {
                OnboardingView(coordinator: coordinator)
            } else {
                MainTabView(coordinator: coordinator)
            }
        }
        .animation(.default, value: coordinator.showsOnboarding)
        .overlay(alignment: .top) { toast }
        .animation(.snappy, value: coordinator.toastMessage)
    }

    @ViewBuilder
    private var toast: some View {
        if let message = coordinator.toastMessage {
            Text(message)
                .font(.footnote.weight(.medium))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.horizontal, 24)
                .padding(.top, 4)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture { coordinator.toastMessage = nil }
                .task(id: message) {
                    AccessibilityNotification.Announcement(message).post()
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { coordinator.toastMessage = nil }
                }
        }
    }
}
