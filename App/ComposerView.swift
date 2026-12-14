import BismuthMobileKit
import PhotosUI
import SwiftUI

/// The message box: photos, camera, Send; "Reply running" with Stop while a reply is generating.
struct ComposerView: View {
    let chat: ChatModel
    let disabled: Bool
    let commands: [RemoteCommandInfo]

    @Environment(\.dynamicTypeSize) private var sizeClass
    @State private var text = AppState.shared.launch.screen == "slash" ? "/" : ""
    @State private var photos: [Data] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var sendError: String?
    @State private var sending = false

    private var suggestions: [RemoteCommandInfo] { SlashCommands.matches(text, in: commands) }
    private var running: Bool { chat.flags.generating }
    private var canSend: Bool {
        !disabled && !running && !sending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !photos.isEmpty)
    }

    var body: some View {
        VStack(spacing: 8) {
            if running {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        ProgressView()
                        Text("Reply running").font(.subheadline.weight(.semibold))
                        Spacer()
                        stopButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Reply running").font(.subheadline.weight(.semibold))
                        stopButton
                    }
                }
            }
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(photos.indices, id: \.self) { index in
                            thumbnail(index)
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
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
        .onChange(of: picked) { _, items in Task { await load(items) } }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in
                if let data { photos.append(data) }
                showCamera = false
            }
            .ignoresSafeArea()
        }
    }

    private var stopButton: some View {
        Button("Stop", systemImage: "stop.fill") { Task { await chat.stop() } }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.small).fixedSize()
    }

    private func thumbnail(_ index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            if let image = UIImage(data: photos[index]) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
                    .accessibilityLabel("Photo \(index + 1)")
            }
            Button { photos.remove(at: index) } label: {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
            }
            .accessibilityLabel("Remove photo \(index + 1)")
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { photos.append(data) }
        }
        picked = []
    }

    private func send() async {
        sending = true
        defer { sending = false }
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        sendError = await chat.send(message, photos: photos)
        if sendError == nil {
            text = ""
            photos = []
        }
    }
}
