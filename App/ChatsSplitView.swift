import SwiftUI

/// The chat list beside the open chat. A wide window (the open Duo, an iPad-sized scene) shows both columns; a narrow
/// one (the outer display, an iPhone) collapses to a stack that pushes the chat over the list. The selection is
/// `AppState.path`, so there is still one chat model and every way of opening a chat goes through the same place.
struct ChatsSplitView: View {
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var compactColumn: NavigationSplitViewColumn

    init() {
        _compactColumn = State(initialValue: AppState.shared.selection == nil ? .sidebar : .detail)
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            ChatListView()
        } detail: {
            switch app.selection {
            case .chat(let id)?:
                ChatView(chatID: id)
            case nil:
                ContentUnavailableView("No chat open", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Choose a chat, or start a new one."))
            }
        }
        .onChange(of: app.selection) { _, selection in compactColumn = selection == nil ? .sidebar : .detail }
        // Back in the collapsed stack: forget the chat, so opening the same one again (row or notification) works.
        .onChange(of: compactColumn) { _, column in
            if column == .sidebar, horizontalSizeClass == .compact, app.selection != nil { app.selection = nil }
        }
    }
}
