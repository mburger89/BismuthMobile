import BismuthMobileKit
import SwiftUI

/// The chat's working notes; Edit changes the goal, plan, now and next.
struct TaskCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    let chat: ChatModel
    let canEdit: Bool
    @State private var draft: TaskCardDraft?

    private var card: TaskCard { chat.card }

    var body: some View {
        NavigationStack {
            Group {
                if draft != nil { editor } else { reader }
            }
            .task {
                #if DEBUG
                if AppState.shared.launch.screen == "task-edit" { try? await Task.sleep(for: .seconds(1)); draft = TaskCardDraft(card) }
                #endif
            }
            .navigationTitle("Task card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if draft != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { draft = nil } }
                    ToolbarItem(placement: .prominentAction) { Button("Save", role: .confirm) { Task { await save() } } }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        if canEdit { Button("Edit", systemImage: "pencil") { draft = TaskCardDraft(card) } }
                    }
                    ToolbarItem(placement: .prominentAction) { Button("Done", role: .confirm) { dismiss() } }
                }
            }
        }
    }

    private func save() async {
        guard let draft else { return }
        for edit in draft.edits(against: card) { await chat.editCard(edit) }
        self.draft = nil
    }

    private var editor: some View {
        Form {
            Section("Goal") { TextField("Goal", text: field(\.goal), axis: .vertical) }
            Section {
                TextField("One step per line", text: field(\.plan), axis: .vertical).lineLimit(3...12)
            } header: {
                Text("Plan")
            } footer: {
                Text("Edited plan steps start as not done.")
            }
            Section("Now") { TextField("Now", text: field(\.now), axis: .vertical) }
            Section("Next") { TextField("Next", text: field(\.next), axis: .vertical) }
        }
    }

    private func field(_ keyPath: WritableKeyPath<TaskCardDraft, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: keyPath] ?? "" }, set: { draft?[keyPath: keyPath] = $0 })
    }

    private var reader: some View {
        List {
            if card.isEmpty {
                ContentUnavailableView("Nothing on the task card", systemImage: "checklist")
            }
            if let goal = card.goal { Section("Goal") { Text(goal.text) } }
            if !card.plan.isEmpty {
                Section("Plan") {
                    ForEach(Array(card.plan.enumerated()), id: \.offset) { _, item in
                        Label {
                            Text(item.text)
                        } icon: {
                            Image(systemName: icon(item.status)).foregroundStyle(item.status == .done ? .green : .secondary)
                        }
                        .accessibilityValue(item.status.rawValue)
                    }
                }
            }
            if let now = card.now { Section("Now") { Text(now.text) } }
            if let next = card.next { Section("Next") { Text(next.text) } }
            if !card.decisions.isEmpty {
                Section("Decisions") { ForEach(Array(card.decisions.enumerated()), id: \.offset) { _, line in Text(line.text) } }
            }
            if !card.earlier.isEmpty {
                Section("Earlier goals") {
                    ForEach(Array(card.earlier.enumerated()), id: \.offset) { _, goal in
                        Label(goal.text, systemImage: goal.done ? "checkmark.circle" : "circle")
                    }
                }
            }
        }
    }

    private func icon(_ status: PlanStatus) -> String {
        switch status {
        case .todo: "circle"
        case .doing: "circle.dotted.circle"
        case .done: "checkmark.circle.fill"
        }
    }
}
