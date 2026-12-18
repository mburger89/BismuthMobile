import BismuthMobileKit
import SwiftUI

/// The line under the prompt box: model, context fill and reply speed, in the words of `ChatStatus`.
struct StatusLineView: View {
    let status: ChatStatus
    let onModelTap: () -> Void

    private var contextColor: Color {
        switch status.contextLevel {
        case .amber: Color.orange
        case .red: Color.red
        default: Color.secondary
        }
    }

    var body: some View {
        if let name = status.modelName {
            HStack(spacing: 0) {
                Button(action: onModelTap) {
                    Text(name).lineLimit(1).truncationMode(.tail)
                }
                .buttonStyle(.plain)
                .layoutPriority(0)
                if let context = status.contextBarText, let percent = status.contextPercent {
                    separator
                    HStack(spacing: 0) {
                        Text("Ctx ")
                        Text(context).foregroundStyle(contextColor)
                    }
                    .lineLimit(1).fixedSize()
                    .layoutPriority(1)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Context \(percent)%")
                }
                if let speed = status.speedText {
                    separator
                    Text(speed).lineLimit(1).fixedSize().layoutPriority(1)
                }
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private var separator: some View {
        Text(ChatStatus.separator).lineLimit(1).fixedSize().layoutPriority(1)
            .accessibilityHidden(true)
    }
}
