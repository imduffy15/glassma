import GlassMACore
import SwiftUI

/// Artwork with a quiet placeholder.
struct Artwork: View {
    let url: String?
    var cornerRadius: CGFloat = 8
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                Image(systemName: "music.note")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.tertiary)
                    .containerRelativeFrameFallback()
            }
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .accessibilityHidden(true)
            // AsyncImage stays blank for good when a tab switch cancels its load; this starts over.
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, let source = URL(string: url) else {
            image = nil
            return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: source), !Task.isCancelled else { return }
        image = await UIImage(data: data)?.byPreparingForDisplay()
    }
}

private extension View {
    /// Keeps the placeholder glyph at a third of the artwork, whatever its size.
    func containerRelativeFrameFallback() -> some View {
        GeometryReader { geo in
            self.frame(width: geo.size.width / 3, height: geo.size.height / 3)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

/// Settings row in the style of the system Settings app.
struct SettingsRow: View {
    let title: String
    let symbol: String
    let color: Color
    var value: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
            Spacer()
            if let value {
                Text(value).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.accentColor, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension MaConnectionState {
    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var needsSignIn: Bool {
        if case .error(_, let authRequired) = self { return authRequired }
        return false
    }

    var shortLabel: String {
        switch self {
        case .connected: "Connected"
        case .connecting, .authenticating: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .error(_, let authRequired): authRequired ? "Sign in" : "Offline"
        case .disconnected: "Offline"
        }
    }

    /// Why the server isn't connected, when there is something to say.
    var problem: String? {
        switch self {
        case .reconnecting(let reason): reason
        case .error(let message, _): message
        default: nil
        }
    }
}
