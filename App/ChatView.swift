import BismuthMobileKit
import SwiftUI

struct ChatView: View {
    @Environment(AppState.self) private var app
    let chatID: UUID?

    private var chat: ChatModel { app.chat }

    private var lastSeen: Date? {
        if case .unreachable(let seen) = app.connection.state { seen } else { nil }
    }

    private var isUnreachable: Bool {
        if case .unreachable = app.connection.state { true } else { false }
    }

    var body: some View {
        @Bindable var app = app
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if isUnreachable { ConnectionBanner(lastSeen: lastSeen) }
                    if chat.hasMoreBefore {
                        Button("Load earlier messages") { Task { await chat.olderBlocks() } }
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(chat.blocks, id: \.block.blockID) { block in
                        BlockView(block: block, canAct: !chat.isReadOnly)
                    }
                    if let error = chat.lastError, !isUnreachable {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.blocks.count) { withAnimation { proxy.scrollTo("bottom") } }
            .onChange(of: chat.blocks.last?.block.textLength) { proxy.scrollTo("bottom") }
        }
        .safeAreaInset(edge: .bottom) { ComposerView(chat: chat, disabled: chat.isReadOnly || isUnreachable) }
        .navigationTitle(chat.title.isEmpty ? "New chat" : chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Task card", systemImage: "checklist") { app.showTaskCard = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Model: \(chat.modelName ?? "Choose")", systemImage: "cpu") { app.showModels = true }
                        .disabled(chat.isReadOnly)
                    Toggle("Thinking", systemImage: "brain", isOn: Binding(get: { chat.flags.thinking },
                                                                             set: { on in Task { await chat.setThinking(on) } }))
                        .disabled(chat.isReadOnly)
                    Button("Run again", systemImage: "arrow.clockwise") { Task { await chat.rerun() } }
                        .disabled(chat.isReadOnly || chat.flags.generating)
                }
            }
        }
        .sheet(isPresented: $app.showTaskCard) { TaskCardSheet(card: chat.card) }
        .sheet(isPresented: $app.showModels) { ModelPickerView() }
        .task(id: chatID) { await chat.open(chatID) }
    }
}

extension StoredBlock {
    var blockID: String {
        switch self {
        case .user(let id, _, _), .assistant(let id, _, _), .thinking(let id, _), .notice(let id, _, _), .tool(let id, _),
             .compaction(let id, _): id
        }
    }

    /// Changes while a reply streams, so the view can follow it to the bottom.
    var textLength: Int? {
        switch self {
        case .assistant(_, let text, _), .thinking(_, let text): text.count
        default: nil
        }
    }
}
