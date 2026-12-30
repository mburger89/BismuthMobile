import BismuthMobileKit
import SwiftUI

/// What the cards of the open chat need of its scroll view.
@MainActor @Observable
final class TranscriptState {
    /// The height that can be seen between the bars.
    var viewport = 0.0
    @ObservationIgnored var proxy: ScrollViewProxy?
    @ObservationIgnored let texts = ToolCallTextCache()
}

struct ChatView: View {
    @Environment(AppState.self) private var app
    let chatID: UUID?
    @State private var editing: EditTarget?
    @State private var cards = TranscriptState()
    /// Held here so that the box keeps what is typed when the Duo folds or opens.
    @State private var draft = ComposerDraft()

    private var chat: ChatModel { app.chat }

    private var lastSeen: Date? {
        if case .unreachable(let seen) = app.connection.state { seen } else { nil }
    }

    private var isUnreachable: Bool {
        if case .unreachable = app.connection.state { true } else { false }
    }

    var body: some View {
        @Bindable var app = app
        ComposerArrangement {
            transcript
        } composer: {
            ComposerView(chat: chat, disabled: chat.isReadOnly || isUnreachable, commands: app.connection.commands,
                         onModelTap: { app.showModels = true }, draft: draft)
        }
        .navigationTitle(chat.title.isEmpty ? "New chat" : chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationSubtitle(chat.modelName ?? "")
        .toolbar { toolbarItems }
        .sheet(isPresented: $app.showTaskCard) { TaskCardSheet(chat: chat, canEdit: !chat.isReadOnly && !isUnreachable) }
        .sheet(isPresented: $app.showModels) { ModelPickerView() }
        .sheet(item: $editing) { target in EditMessageSheet(chat: chat, target: target) }
        .onChange(of: chatID) {
            editing = nil
            cards.texts.clear()
        }
        .task(id: chatID) {
            await chat.open(chatID)
            #if DEBUG
            if app.launch.screen == "slash" { draft.text = "/" }
            if app.launch.screen == "edit", case .user(let id, let text, _)? = chat.blocks.first?.block {
                editing = EditTarget(id: id, text: text)
            }
            #endif
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            let waiting = chat.blocks.firstIndex(where: \.block.isAwaitingApproval) ?? chat.blocks.endIndex
            ScrollView {
                // A waiting call and what follows it are laid out in full: a lazy stack guesses the height of what it
                // has not drawn, and a long command then opens blank or part way up, away from its buttons.
                VStack(alignment: .leading, spacing: 14) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if isUnreachable { ConnectionBanner(lastSeen: lastSeen) }
                        if chat.hasMoreBefore {
                            Button("Load earlier messages") { Task { await chat.olderBlocks() } }
                                .frame(maxWidth: .infinity)
                        }
                        rows(chat.blocks[..<waiting])
                    }
                    rows(chat.blocks[waiting...])
                    if let error = chat.lastError, !isUnreachable {
                        Text(error).font(.callout).foregroundStyle(.red)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal)
            }
            .defaultScrollAnchor(.bottom)
            // What arrives under a waiting call must not push it out from under the reader.
            .defaultScrollAnchor(chat.blocks.last?.block.isAwaitingApproval == false && waiting < chat.blocks.endIndex
                                 ? .top : .bottom, for: .sizeChanges)
            .onGeometryChange(for: Double.self, of: { $0.size.height }, action: { cards.viewport = $0 })
            .environment(cards)
            .onAppear { cards.proxy = proxy }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: arrived) { old, new in
                let added = new.count != old.count
                if added { cards.texts.keep(Set(chat.blocks.map(\.block.blockID))) }
                guard TranscriptFollow.toBottom(grew: added || new.length != old.length, waiting: new.waiting,
                                                before: old.waiting) else { return }
                withAnimation(added ? .default : nil) { proxy.scrollTo("bottom") }
            }
        }
    }

    /// What of the transcript decides whether it goes to its end.
    private struct Arrived: Equatable {
        let count: Int
        let length: Int?
        let waiting: [String]
    }

    private var arrived: Arrived {
        Arrived(count: chat.blocks.count, length: chat.blocks.last?.block.textLength,
                waiting: chat.blocks.filter(\.block.isAwaitingApproval).map(\.block.blockID))
    }

    private func rows(_ blocks: ArraySlice<RemoteBlock>) -> some View {
        ForEach(blocks, id: \.block.blockID) { block in
            BlockView(block: block, canAct: !chat.isReadOnly && !chat.flags.generating) { id, text in
                editing = EditTarget(id: id, text: text)
            }
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if chat.flags.generating {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Stop", systemImage: "stop.fill") { Task { await chat.stop() } }
            }
            .overflow(.high)
        }
        ToolbarItem(placement: .pinnedAction) {
            Button("Task card", systemImage: "checklist") { app.showTaskCard = true }
        }
        .overflow(.medium)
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
        .overflow(.low)
    }
}

extension StoredBlock {
    var blockID: String {
        switch self {
        case .user(let id, _, _), .assistant(let id, _, _), .thinking(let id, _), .notice(let id, _, _), .tool(let id, _),
             .compaction(let id, _): id
        }
    }

    var isAwaitingApproval: Bool {
        if case .tool(_, let record) = self { record.status == .awaitingApproval } else { false }
    }

    /// Changes while a reply streams, so the view can follow it to the bottom.
    var textLength: Int? {
        switch self {
        case .assistant(_, let text, _), .thinking(_, let text): text.count
        default: nil
        }
    }
}

struct EditTarget: Identifiable {
    let id: String
    var text: String
}

/// Rewrites one of the user's messages; the Mac re-runs the chat from there.
struct EditMessageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let chat: ChatModel
    @State var target: EditTarget

    var body: some View {
        NavigationStack {
            TextEditor(text: $target.text)
                .padding(.horizontal)
                .navigationTitle("Edit message")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                    ToolbarItem(placement: .prominentAction) {
                        Button("Send", systemImage: "arrow.up", role: .confirm) {
                            let id = target.id, text = target.text
                            Task { await chat.edit(id, text) }
                            dismiss()
                        }
                        .disabled(target.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}
