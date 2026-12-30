import BismuthMobileKit
import PhotosUI
import SwiftUI

/// The message box: photos, camera, Send; a line with Stop while a reply is generating or waits for the person.
struct ComposerView: View {
    let chat: ChatModel
    let disabled: Bool
    let commands: [RemoteCommandInfo]
    let onModelTap: () -> Void

    @Environment(\.dynamicTypeSize) private var sizeClass
    @State private var text = AppState.shared.launch.screen == "slash" ? "/" : ""
    @State private var photos: [DraftPhoto] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var sendError: String?
    @State private var sending = false

    private var suggestions: [RemoteCommandInfo] { SlashCommands.matches(text, in: commands) }
    private var running: Bool { chat.flags.generating }
    private var canSend: Bool {
        !disabled && (!running || chat.supportsQueue) && !sending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !photos.isEmpty)
    }

    var body: some View {
        VStack(spacing: 8) {
            if !chat.queue.isEmpty {
                VStack(spacing: 6) {
                    ForEach(chat.queue) { item in
                        QueueRow(item: item, running: running, disabled: disabled,
                                 onPullBack: { Task { await pullBack(item.id) } },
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
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        // By identity: a thumbnail can be drawn once more after its photo has left the box.
                        ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                            thumbnail(photo, number: index + 1)
                        }
                    }
                }
            }
            if !suggestions.isEmpty {
                ScrollView {
                  VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.name) { command in
                        Button { text = SlashCommands.completion(for: command) } label: {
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
                PhotosPicker(selection: $picked, maxSelectionCount: 8, matching: .images) {
                    Image(systemName: "photo").font(.title3).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Add photos")
                .disabled(disabled)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: { Image(systemName: "camera").font(.title3).frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Take a photo")
                        .disabled(disabled)
                }
                }
                TextField("Message", text: $text, axis: .vertical)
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
        .onChange(of: picked) { _, items in Task { await load(items) } }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in
                if let data { photos.append(DraftPhoto(data)) }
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
            Button { photos.remove(photo.id) } label: {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
            }
            .accessibilityLabel("Remove photo \(number)")
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { photos.append(DraftPhoto(data)) }
        }
        picked = []
    }

    private func send() async {
        sending = true
        defer { sending = false }
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        sendError = await chat.send(message, photos: photos.data)
        if sendError == nil {
            text = ""
            photos = []
        }
    }

    /// Takes a queued message back into the box: its text after what is already typed, and its photos.
    private func pullBack(_ id: String) async {
        guard let pulled = await chat.pullBack(id, currentPhotos: photos.count) else { return }
        text = text.isEmpty ? pulled.text : text + "\n" + pulled.text
        photos += pulled.photos.map(DraftPhoto.init)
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
