import BismuthMobileKit
import SwiftUI

/// One block of the transcript.
struct BlockView: View {
    @Environment(AppState.self) private var app
    let block: RemoteBlock
    let canAct: Bool
    /// Called with the block's id and text when the user picks Edit on their own message.
    var onEdit: ((String, String) -> Void)?

    var body: some View {
        switch block.block {
        case .user(let id, let text, let images):
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(images) { image in
                    Label(image.name, systemImage: "photo").font(.caption).foregroundStyle(.secondary)
                }
                if !text.isEmpty {
                    Text(text)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 18))
                }
                if block.steered == true {
                    Text("Sent while working").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .contextMenu {
                if canAct, let onEdit { Button("Edit", systemImage: "pencil") { onEdit(id, text) } }
            }
            .accessibilityAction(named: "Edit") { if canAct { onEdit?(id, text) } }
        case .assistant(_, let text, _):
            MarkdownView(text: text)
        case .thinking(_, let text):
            DisclosureGroup {
                Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label("Thinking", systemImage: "brain").font(.subheadline).foregroundStyle(.secondary)
            }
        case .notice(let id, let kind, let text):
            VStack(alignment: .leading, spacing: 8) {
                Text(text).font(.footnote).foregroundStyle(kind == .error ? .red : .secondary)
                if id == app.chat.pausedNoticeID { PauseButtons() }
            }
        case .tool(let id, let record):
            ToolCardView(blockID: id, record: record, resultClipped: block.resultClipped, canAct: canAct)
        case .compaction(_, let record):
            Label("Earlier steps summarised (\(record.coveredSteps))", systemImage: "arrow.triangle.merge")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }
}

/// Continue and Stop under the notice of a reply the Mac paused for repeating itself.
struct PauseButtons: View {
    @Environment(AppState.self) private var app
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons }
            VStack(alignment: .leading) { buttons }
        }
        .buttonStyle(.bordered)
        .disabled(!app.chat.canAnswerPause)
    }

    @ViewBuilder private var buttons: some View {
        Button("Continue") { Task { await app.chat.continueReply() } }
        Button("Stop", role: .destructive) { Task { await app.chat.stop() } }
    }
}

/// Prose as Markdown, fenced code as monospaced cards.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownSegment.parse(text).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .prose(let prose): Text(Self.attributed(prose)).frame(maxWidth: .infinity, alignment: .leading)
                case .code(let language, let code): CodeCard(language: language, code: code)
                }
            }
        }
        .textSelection(.enabled)
    }

    static func attributed(_ prose: String) -> AttributedString {
        (try? AttributedString(markdown: prose, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(prose)
    }
}

struct CodeCard: View {
    let language: String?
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let language {
                Text(language).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.system(.callout, design: .monospaced)).fixedSize(horizontal: true, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        .accessibilityLabel("Code")
        .accessibilityValue(code)
    }
}

/// A tool call: what it is, how it went, and Allow once / Always allow / Deny while it waits for an answer.
struct ToolCardView: View {
    @Environment(AppState.self) private var app
    let blockID: String
    let record: ToolBlockRecord
    let resultClipped: Bool
    let canAct: Bool
    /// The drawn heights of what is asked and of the buttons, for the note that it starts above.
    @State private var askedHeight = 0.0
    @State private var buttonsHeight = 0.0

    var body: some View {
        let text = ToolCallText(record)
        let waiting = record.status == .awaitingApproval
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    titleLabel(text.title).lineLimit(1)
                    Spacer(minLength: 8)
                    statusLabel
                }
                VStack(alignment: .leading, spacing: 6) {
                    titleLabel(text.title)
                    statusLabel
                }
            }
            if waiting {
                VStack(alignment: .leading, spacing: 8) {
                    CallArguments(text: text, waiting: true)
                    if let reason = text.reason { Text(reason).font(.callout) }
                }
                .onGeometryChange(for: Double.self, of: { $0.size.height }, action: { askedHeight = $0 })
                // Right by the buttons, and before them for VoiceOver.
                StartsAboveNote(blockID: blockID, note: text.startsAboveNote,
                                asked: askedHeight, buttons: buttonsHeight)
                approvalButtons
                    .onGeometryChange(for: Double.self, of: { $0.size.height }, action: { buttonsHeight = $0 })
            } else {
                CallArguments(text: text, waiting: false)
            }
            if record.snapshotFile != nil && app.chat.supportsToolPictures {
                ToolPictureRow(blockID: blockID, hidden: record.pictureHidden == true, canAct: canAct)
            }
            if let result = record.result, !result.isEmpty {
                DisclosureGroup("Result") {
                    Text(result + (resultClipped ? "\n…" : "")).font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(record.status == .awaitingApproval ? Color.orange : .clear, lineWidth: 1.5) }
    }

    private func titleLabel(_ title: String) -> some View {
        Label(title, systemImage: "wrench.and.screwdriver").font(.subheadline.weight(.semibold))
    }

    private var approvalButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack { buttons }
            VStack(alignment: .leading) { buttons }
        }
        .buttonStyle(.bordered)
        .disabled(!app.chat.canAnswerCall)
    }

    @ViewBuilder private var buttons: some View {
        Button("Allow once") { Task { await app.chat.approve(blockID, always: false) } }.tint(.green)
        Button("Always allow") { Task { await app.chat.approve(blockID, always: true) } }
        Button("Deny", role: .destructive) { Task { await app.chat.deny(blockID) } }
    }

    @ViewBuilder private var statusLabel: some View {
        switch record.status {
        case .awaitingApproval: Badge(text: "Needs OK", color: .orange)
        case .waitingForBrowser, .running: Badge(text: "Running", color: .blue, spinning: true)
        case .done: Label("Done", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .denied: Label("Denied", systemImage: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary)
        case .failed: Label("Failed", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red)
        case .blocked: Label("Blocked", systemImage: "nosign").font(.caption).foregroundStyle(.red)
        case .stopped: Label("Stopped", systemImage: "stop.circle.fill").font(.caption).foregroundStyle(.secondary)
        case .notRun: Label("Not run", systemImage: "minus.circle").font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The arguments of a call. All of them while it waits for an answer, so that nothing is allowed unseen; once answered,
/// their first lines with what is left out counted. Warns under them of what was spelled out.
struct CallArguments: View {
    let text: ToolCallText
    let waiting: Bool
    @State private var showsAll = false

    var body: some View {
        let pieces = waiting || showsAll ? text.pieces : text.preview
        if !pieces.isEmpty {
            // Not lazy: a lazy stack here, inside the chat's, can open a long command as a blank screen.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(pieces) { piece in
                    Text(piece.text)
                        .foregroundStyle(waiting && !piece.isRest ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(.caption, design: .monospaced))
        }
        if !waiting, let omission = text.omission {
            Button(showsAll ? "Show less" : "Show \(omission.words)") { showsAll.toggle() }
                .font(.footnote)
        }
        ForEach(text.warnings, id: \.self) { warning in
            Label {
                Text(warning)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            }
            .font(.footnote)
        }
    }
}

/// Says by the buttons that the start of what is asked is out of sight; a tap goes there.
struct StartsAboveNote: View {
    @Environment(TranscriptState.self) private var transcript
    let blockID: String
    let note: String
    let asked: Double
    let buttons: Double

    var body: some View {
        if ToolCallText.startsAbove(arguments: asked, buttons: buttons, viewport: transcript.viewport) {
            Button {
                withAnimation { transcript.proxy?.scrollTo(blockID, anchor: .top) }
            } label: {
                Label {
                    Text(note)
                } icon: {
                    Image(systemName: "arrow.up").foregroundStyle(.orange).accessibilityHidden(true)
                }
                .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.plain)
        }
    }
}

/// A tool step's picture: fetched on demand from the Mac, decoded off the main thread, with Hide and Show.
struct ToolPictureRow: View {
    @Environment(AppState.self) private var app
    let blockID: String
    let hidden: Bool
    let canAct: Bool
    @State private var image: UIImage?

    var body: some View {
        if hidden {
            HStack(spacing: 4) {
                Text("Image hidden ·").font(.footnote).foregroundStyle(.secondary)
                Button("Show") { Task { await app.chat.setPictureHidden(blockID, hidden: false) } }
                    .font(.footnote).disabled(!canAct)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxHeight: 240).clipShape(.rect(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemFill)).frame(height: 120)
                }
                Button("Hide") { Task { await app.chat.setPictureHidden(blockID, hidden: true) } }
                    .font(.footnote).disabled(!canAct)
            }
            .task(id: "\(blockID)/\(app.chat.pictureRetry)") {
                guard image == nil, let data = await app.chat.picture(blockID) else { return }
                image = await UIImage(data: data)?.byPreparingForDisplay()
            }
        }
    }
}
