import BismuthMobileKit
import SwiftUI

/// The chat's working notes, read-only.
struct TaskCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    let card: TaskCard

    var body: some View {
        NavigationStack {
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
            .navigationTitle("Task card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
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
