import BismuthMobileKit
import PhotosUI
import SwiftUI

/// The message box: photos, camera, Send; a line with Stop while a reply is generating or waits for the person.
struct ComposerView: View {
    let chat: ChatModel
    let disabled: Bool
    let commands: [RemoteCommandInfo]
    let onModelTap: () -> Void
    @Bindable var draft: ComposerDraft

    @Environment(\.dynamicTypeSize) private var sizeClass
    @State private var picked: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCamera = false
    /// The chat in which the photo picker or the camera was opened; it can change while they are up, as on `/new`.
    @State private var photoPlace: ComposerDraft.Place?
    @State private var sendError: String?
    @State private var sending = false

    private var suggestions: [RemoteCommandInfo] { SlashCommands.matches(draft.text, in: commands) }
    private var running: Bool { chat.flags.generating }
    private var canSend: Bool {
        let empty = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.photos.isEmpty
        return !disabled && (!running || chat.supportsQueue) && !sending && !empty
    }

    var body: some View {
        VStack(spacing: 8) {
            if !chat.queue.isEmpty {
                VStack(spacing: 6) {
                    ForEach(chat.queue) { item in
                        QueueRow(item: item, running: running, disabled: disabled,
                                 onPullBack: { Task { await draft.pullBack(item.id, from: chat) } },
                                 onSteer: { Task { await chat.steer(item.id) } },
                                 onDelete: { Task { await chat.deleteQueued(item.id) } })
                    }
                }
            }
            if let row = chat.compactingRow {
                HStack(spacing: 10) {
                    Text("Compacting").font(.subheadline).foregroundStyle(.secondary)
                    if let progress = row.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Compacting")
                .accessibilityValue(row.progress.map { "\(Int($0 * 100)) percent" } ?? "")
            }
            if let state = chat.replyState {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        // Nothing spins while the person is the one to act.
                        if state == .running { ProgressView() }
                        Text(state.words).font(.subheadline.weight(.semibold))
                        Spacer()
                        stopButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(state.words).font(.subheadline.weight(.semibold))
                        stopButton
                    }
                }
            }
            if !draft.photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        // By identity: a thumbnail can be drawn once more after its photo has left the box.
                        ForEach(Array(draft.photos.enumerated()), id: \.element.id) { index, photo in
                            thumbnail(photo, number: index + 1)
                        }
                    }
                }
            }
            if !suggestions.isEmpty {
                ScrollView {
                  VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.name) { command in
                        Button { draft.text = SlashCommands.completion(for: command) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("/" + (command.name.hasPrefix("/") ? String(command.name.dropFirst()) : command.name))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(command.help).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.vertical, 4)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                    }
                  }
                }
                .frame(maxHeight: 200)
                .padding(.horizontal, 12)
                .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
            }
            if let sendError { Text(sendError).font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }
            let layout = sizeClass.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                       : AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
            layout {
                HStack(spacing: 10) {
                // Not a PhotosPicker, which says nothing when it opens.
                Button {
                    photoPlace = draft.place
                    showPhotos = true
                } label: {
                    Image(systemName: "photo").font(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Add photos")
                .disabled(disabled)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        photoPlace = draft.place
                        showCamera = true
                    } label: { Image(systemName: "camera").font(.title3).frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Take a photo")
                        .disabled(disabled)
                }
                }
                TextField("Message", text: $draft.text, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
                    .disabled(disabled)
                Button { Task { await send() } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.largeTitle).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Send")
                .disabled(!canSend)
            }
            StatusLineView(status: chat.status, onModelTap: onModelTap)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
        .onChange(of: chat.chatID, initial: true) {
            draft.show(chat.chatID)
            sendError = nil
        }
        .photosPicker(isPresented: $showPhotos, selection: $picked, maxSelectionCount: 8, matching: .images)
        .onChange(of: picked) { _, items in Task { await load(items) } }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in
                if let data, let photoPlace { draft.add(data, to: photoPlace) }
                showCamera = false
            }
            .ignoresSafeArea()
        }
    }

    private var stopButton: some View {
        Button("Stop", systemImage: "stop.fill") { Task { await chat.stop() } }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.small).fixedSize()
    }

    private func thumbnail(_ photo: DraftPhoto, number: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: photo.data) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
                    .accessibilityLabel("Photo \(number)")
            }
            Button { draft.photos.remove(photo.id) } label: {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
            }
            .accessibilityLabel("Remove photo \(number)")
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        // Emptying the selection below comes through here too.
        guard !items.isEmpty, let photoPlace else { return }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { draft.add(data, to: photoPlace) }
        }
        picked = []
    }

    private func send() async {
        sending = true
        defer { sending = false }
        // The chat may be another one by the time the Mac answers, as after `/new`.
        let origin = draft.place
        let chatID = chat.chatID
        let message = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let failure = await chat.send(message, photos: draft.photos.data)
        if failure == nil { draft.sent(from: origin) }
        // Another chat's box does not say why this one's message stayed.
        if chat.chatID == chatID { sendError = failure }
    }
}

/// One queued message above the box, with the same states and words as the Mac.
private struct QueueRow: View {
    let item: RemoteQueueItem
    let running: Bool
    let disabled: Bool
    let onPullBack: () -> Void
    let onSteer: () -> Void
    let onDelete: () -> Void

    private var takenLine: String {
        item.takenBy == "Terminal" ? "Editing in Terminal" : "Editing on \(item.takenBy ?? "another device")"
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPullBack) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text.isEmpty ? "Photos" : item.text).font(.subheadline).lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if item.imageCount > 0 {
                        Label("\(item.imageCount)", systemImage: "photo").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(disabled || item.state == .taken)
            .accessibilityHint("Edit this message")
            switch item.state {
            case .queued:
                Button(running ? "Steer" : "Send", action: onSteer)
                    .buttonStyle(.bordered).controlSize(.small).disabled(disabled)
                deleteButton
            case .steering:
                Text("Steering…").font(.caption).foregroundStyle(.secondary)
                deleteButton
            case .taken:
                Text(takenLine).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
    }

    private var deleteButton: some View {
        Button(action: onDelete) {
            Image(systemName: "xmark.circle.fill").font(.title3).frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(disabled)
        .accessibilityLabel("Remove queued message")
    }
}
