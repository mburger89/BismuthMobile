import BismuthMobileKit
import SwiftUI

struct ChatListView: View {
    @Environment(AppState.self) private var app
    @State private var deleting: RemoteChat?

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            List {
                if let status = statusRow { status.listRowSeparator(.hidden) }
                ForEach(app.list.chats, id: \.id) { chat in
                    NavigationLink(value: Route.chat(chat.id)) { ChatRow(chat: chat) }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = chat }
                            if chat.state.isBusy {
                                Button("Stop", systemImage: "stop.fill") { Task { await app.list.stop(chat.id) } }
                                    .tint(.orange)
                            }
                        }
                }
                if let error = app.list.lastError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
            .listStyle(.plain)
            .overlay {
                if app.list.chats.isEmpty, case .connected = app.connection.state {
                    ContentUnavailableView("No chats yet", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Start one with the new chat button."))
                }
            }
            .refreshable { await app.list.refresh() }
            .navigationTitle("Chats")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .chat(let id): ChatView(chatID: id)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { app.showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New chat", systemImage: "square.and.pencil") { app.path = [.chat(nil)] }
                        .disabled(!isConnected)
                }
            }
            .sheet(isPresented: $app.showSettings) { SettingsView() }
            .confirmationDialog("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { chat in
                Button("Delete \(chat.title)", role: .destructive) { Task { await app.list.delete(chat.id) } }
            } message: { _ in Text("It is deleted on your Mac too.") }
        }
    }

    private var isConnected: Bool {
        if case .connected = app.connection.state { true } else { false }
    }

    private var statusRow: ConnectionStatusRow? {
        switch app.connection.state {
        case .connecting: ConnectionStatusRow(lastSeen: nil, connecting: true)
        case .unreachable(let lastSeen): ConnectionStatusRow(lastSeen: lastSeen, connecting: false)
        default: nil
        }
    }
}

struct ConnectionStatusRow: View {
    let lastSeen: Date?
    let connecting: Bool

    var body: some View {
        if connecting {
            HStack(spacing: 8) {
                ProgressView()
                Text("Connecting to your Mac…").font(.subheadline)
            }
            .accessibilityElement(children: .combine)
        } else {
            ConnectionBanner(lastSeen: lastSeen)
        }
    }
}

extension RemoteChatState {
    /// True while a reply or tool run is going and can be stopped.
    var isBusy: Bool {
        switch self {
        case .generating, .runningStep, .awaitingApproval, .compacting: true
        case .idle, .saveFailed: false
        }
    }
}

struct ChatRow: View {
    @Environment(\.dynamicTypeSize) private var sizeClass
    let chat: RemoteChat

    var body: some View {
        let layout = sizeClass.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                   : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(chat.title.isEmpty ? "New chat" : chat.title).font(.headline).lineLimit(sizeClass.isAccessibilitySize ? 4 : 2)
                Text(chat.updatedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
            if !sizeClass.isAccessibilitySize { Spacer(minLength: 8) }
            badge
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var badge: some View {
        switch chat.state {
        case .generating: Badge(text: "Running", color: .blue, spinning: true)
        case .runningStep(let step, _): Badge(text: "Step \(step)", color: .blue, spinning: true)
        case .awaitingApproval: Badge(text: "Needs OK", color: .orange, symbol: "hand.raised.fill")
        case .compacting: Badge(text: "Compacting", color: .blue, spinning: true)
        case .saveFailed: Badge(text: "Not saved", color: .red, symbol: "exclamationmark.triangle.fill")
        case .idle: EmptyView()
        }
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var symbol: String?
    var spinning = false

    var body: some View {
        HStack(spacing: 4) {
            if spinning { ProgressView().controlSize(.mini) }
            if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.15), in: .capsule)
    }
}
