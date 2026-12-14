import BismuthMobileKit
import SwiftUI

struct ModelPickerView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var picker: ModelPickerModel?

    var body: some View {
        NavigationStack {
            Group {
                if let picker {
                    list(picker)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
        .task {
            let model = ModelPickerModel(connection: app.connection)
            picker = model
            await model.load()
            #if DEBUG
            if app.launch.screen == "confirm", let row = model.models.rows.first(where: { !$0.isLoaded && $0.disabledReason == nil }) {
                await model.select(row)
            }
            #endif
        }
    }

    private func list(_ picker: ModelPickerModel) -> some View {
        List {
            ForEach(picker.models.rows, id: \.id) { row in
                Button { Task { await picker.select(row) } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).foregroundStyle(.primary)
                            if let reason = row.disabledReason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                            else if let badge = row.badge { Text(badge).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if row.isLoaded { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Loaded") }
                    }
                }
                .disabled(row.disabledReason != nil)
            }
            if let line = picker.models.loadLine { Section { Text(line).font(.footnote).foregroundStyle(.secondary) } }
            if let error = picker.lastError { Section { Text(error).foregroundStyle(.red) } }
        }
        .confirmationDialog(ModelPickerModel.stopQuestion(count: picker.pendingStop?.count ?? 0),
                            isPresented: Binding(get: { picker.pendingStop != nil }, set: { if !$0 { picker.cancel() } }),
                            titleVisibility: .visible) {
            Button("Switch anyway", role: .destructive) { Task { await picker.confirm() } }
            Button("Cancel", role: .cancel) { picker.cancel() }
        }
        .onChange(of: picker.didSwitch) { _, done in if done { dismiss() } }
    }
}
