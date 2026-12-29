import BismuthMobileKit
import SwiftUI

/// Switches on where the connection stands: pairing when not paired, the chat list otherwise.
struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            // Pairing connects before it has paired: stay on the pairing screen, which shows the progress and a failure.
            switch app.pairing.isPairing ? .notPaired : app.connection.state {
            case .notPaired:
                PairingView()
            case .updateNeeded(let phone):
                UpdateNeededView(phone: phone)
            case .connecting, .connected, .unreachable:
                ChatsSplitView()
            }
        }
        .task { await app.start() }
        .onChange(of: isConnected) { _, connected in
            if connected { Task { await app.didConnect() } }
        }
        .onChange(of: scenePhase) { _, phase in
            // Only the background means away; the notification shade (inactive) keeps the app in the foreground.
            Task { await app.setActive(phase != .background) }
        }
    }

    private var isConnected: Bool {
        if case .connected = app.connection.state { true } else { false }
    }
}

struct UpdateNeededView: View {
    let phone: Bool

    var body: some View {
        ContentUnavailableView {
            Label("Update needed", systemImage: "arrow.down.app")
        } description: {
            Text(phone ? "Update Bismuth on your iPhone to talk to your Mac." : "Update Bismuth on your Mac to talk to this iPhone.")
        }
    }
}

/// "Can't reach your Mac", with when it was last seen.
struct ConnectionBanner: View {
    let lastSeen: Date?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Can't reach your Mac").font(.subheadline.weight(.semibold))
                if let lastSeen {
                    Text("Last seen \(lastSeen.formatted(date: .omitted, time: .shortened))").font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.18), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
