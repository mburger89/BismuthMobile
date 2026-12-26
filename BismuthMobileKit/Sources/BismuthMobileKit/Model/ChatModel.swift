import BismuthWire
import Foundation
import Observation

/// One chat as the phone shows it: the transcript built from the Mac's snapshot and live events, or the cached copy,
/// read-only, while the Mac is out of reach.
@MainActor @Observable
public final class ChatModel {
    public var blocks: [RemoteBlock] = []
    public var flags = RemoteFlags()
    public var card = TaskCard()
    /// True while showing the cached copy: nothing can be sent.
    public var isReadOnly = true
    public private(set) var chatID: UUID?
    public private(set) var title = ""
    public private(set) var hasMoreBefore = false
    public private(set) var modelName: String?
    public private(set) var permissionLevel: PermissionLevel?
    public private(set) var loadLine: String?
    /// The messages waiting in this chat's queue on the Mac, oldest first.
    public private(set) var queue: [RemoteQueueItem] = []
    /// True when the Mac speaks protocol 3 or later, so it queues messages sent during a reply.
    public var supportsQueue: Bool { connection.negotiatedVersion >= 3 }
    /// True when the Mac speaks protocol 4 or later, so it serves tool pictures. An older Mac can't decode the picture
    /// requests, so none is ever sent to it.
    public var supportsToolPictures: Bool { connection.negotiatedVersion >= 4 }
    /// The notice block the Continue and Stop buttons go under; non-nil exactly while the Mac has the reply paused.
    public var pausedNoticeID: String? { flags.pausedNoticeID }
    /// Continue and Stop work while the reply is paused. A paused reply still counts as generating, so only read-only blocks them.
    public var canAnswerPause: Bool { !isReadOnly }
    /// Allow and Deny work while a call waits. The Mac keeps generating during the wait, so that does not block them;
    /// a cached copy and a Mac out of reach do, as they do the composer.
    public var canAnswerCall: Bool {
        if case .unreachable = connection.state { return false }
        return !isReadOnly
    }
    /// What the bar above the message box says while a reply is under way; nil when none is.
    public var replyState: ReplyState? {
        guard flags.generating else { return nil }
        let waits = blocks.contains { block in
            if case .tool(_, let record) = block.block { record.status == .awaitingApproval } else { false }
        }
        return waits ? .waitingForYou : .running
    }
    /// The line under the prompt box: model, context fill and reply speed. The snapshot's model name is the fallback.
    public var status: ChatStatus { ChatStatus(flags: flags, fallbackModelName: modelName) }
    /// The compaction row above the composer: nil when none runs, else how far it is (nil inside for a Mac that sends no number).
    public var compactingRow: CompactingRow? {
        flags.compacting ? CompactingRow(progress: flags.compactionProgress) : nil
    }
    /// The last refusal or failure from a command, for the screen to show.
    public private(set) var lastError: String?
    /// Called when the Mac says the chat list changed, so the list can refresh.
    @ObservationIgnored public var onChatListChanged: (@MainActor () -> Void)?
    /// Called when the Mac moved this phone's chat to another one (for example after `/new`), so the screen can show it.
    @ObservationIgnored public var onChatSwitched: (@MainActor (UUID) -> Void)?

    static let snapshotBlocks = 100
    static let olderPage = 50
    /// The Mac takes at most this many images in one message, and says so in these words.
    static let photosPerMessage = 8
    static let tooManyPhotos = "Up to 8 images per message."

    @ObservationIgnored private let connection: MacConnection
    @ObservationIgnored private let cache: OfflineCache?
    @ObservationIgnored private var listener: Task<Void, Never>?
    /// A new chat was asked for and has not been made yet (the Mac was out of reach).
    @ObservationIgnored private var wantsNewChat = false
    /// Photos of the messages this phone queued, by queue item id, until the id leaves the queue.
    @ObservationIgnored private var keptPhotos: [String: [Data]] = [:]
    /// Bumped each time the connection comes back, so a picture row whose fetch failed asks again once.
    public private(set) var pictureRetry = 0
    static let pictureCacheLimit = 20
    /// Fetched pictures, least recently used first.
    @ObservationIgnored private var pictureCache: [(id: String, data: Data)] = []
    @ObservationIgnored private var pictureFetches: [String: Task<Data?, Never>] = [:]
    /// Bumped when the open chat changes, so a fetch that finishes afterwards is not cached.
    @ObservationIgnored private var pictureEpoch = 0
    static let hasPictures = "Has pictures — edit it on the Mac"

    public init(connection: MacConnection, cache: OfflineCache? = nil) {
        self.connection = connection
        self.cache = cache
    }

    // MARK: Opening

    /// Opens a chat, or a new one for nil. Falls back to the cached copy when the Mac cannot be reached.
    public func open(_ id: UUID?) async {
        startListening()
        if connection.state == .notPaired { cache?.clear() }
        // Opening the chat that is already open keeps its queue, and the photos kept for it, until the snapshot replaces them.
        let otherChat = id == nil || id != chatID
        chatID = id
        lastError = nil
        if otherChat { setQueue([]); flags = RemoteFlags(); clearPictures() }
        if let id { showCache(id) } else { blocks = []; card = TaskCard(); flags = RemoteFlags(); title = "" }
        isReadOnly = true
        wantsNewChat = id == nil
        do {
            let opened = try await connection.request(id.map { .open(chatID: $0) } ?? .newChat)
            if case .refused(let text) = opened { lastError = text; return }
            try await attach()
            wantsNewChat = false
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The connection came up. A chat that was opened while it was down (a cold launch from a notification, or the phone
    /// started offline) still shows its cached copy, read-only: open and attach it now. A live chat is left alone.
    public func reattachIfNeeded() async {
        guard isReadOnly else { return }
        if chatID != nil {
            await reattach()
        } else if wantsNewChat {
            await open(nil)
        }
    }

    private func showCache(_ id: UUID) {
        let cached = cache?.blocks(for: id)
        blocks = cached ?? []
        title = cache?.chats().first { $0.id == id }?.title ?? title
    }

    private func attach() async throws {
        guard case .snapshot(let snapshot) = try await connection.request(.attach(lastBlocks: Self.snapshotBlocks)) else { return }
        apply(snapshot)
    }

    private func apply(_ snapshot: RemoteSnapshot) {
        chatID = snapshot.chatID
        title = snapshot.title
        modelName = snapshot.modelName
        card = snapshot.card
        blocks = snapshot.blocks
        hasMoreBefore = snapshot.hasMoreBefore
        flags = snapshot.flags
        permissionLevel = snapshot.permissionLevel
        loadLine = snapshot.loadLine
        setQueue(snapshot.queue ?? [])
        isReadOnly = false
        cache?.save(chatID: snapshot.chatID, blocks: blocks)
    }

    /// After a reconnect the Mac knows nothing of this connection's chat: open it again and replace the transcript.
    private func reattach() async {
        guard let chatID else { return }
        do {
            if case .refused(let text) = try await connection.request(.open(chatID: chatID)) { lastError = text; return }
            try await attach()
        } catch {
            isReadOnly = true
        }
    }

    // MARK: Events

    private func startListening() {
        guard listener == nil else { return }
        let events = connection.events
        listener = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                await self.apply(event)
            }
        }
    }

    func apply(_ event: RemoteEvent) async {
        switch event {
        case .blockAppended(let block): upsert(block)
        case .textAppended(let id, let text): append(text, to: id)
        case .blockChanged(let block): upsert(block)
        case .blocksTruncated(let after):
            if let after {
                if let index = blocks.firstIndex(where: { $0.block.blockID == after }) { blocks.removeSubrange((index + 1)...) }
            } else {
                blocks = []
            }
        case .blockRemoved(let id): blocks.removeAll { $0.block.blockID == id }
        case .cardChanged(let new): card = new
        case .flagsChanged(let new):
            let finished = flags.generating && !new.generating
            flags = new
            if let name = new.modelName, name != modelName { modelName = name }
            if finished { saveToCache() }
        case .loadChanged(let line): loadLine = line
        case .queueChanged(let items): setQueue(items)
        case .chatListChanged: onChatListChanged?()
        case .chatSwitched(let id, let newTitle):
            onChatListChanged?()
            guard id != chatID else { break }
            title = newTitle
            onChatSwitched?(id)
            await open(id)
        case .fellBehind:
            pictureRetry += 1
            if chatID != nil { isReadOnly = true }
            await reattach()
        case .approvalNeeded, .unknown: break
        }
    }

    private func upsert(_ block: RemoteBlock) {
        if let index = blocks.firstIndex(where: { $0.block.blockID == block.block.blockID }) {
            blocks[index] = block
        } else {
            blocks.append(block)
        }
    }

    private func append(_ piece: String, to id: String) {
        guard let index = blocks.lastIndex(where: { $0.block.blockID == id }) else { return }
        switch blocks[index].block {
        case .assistant(let id, let text, let model): blocks[index].block = .assistant(id: id, text: text + piece, modelName: model)
        case .thinking(let id, let text): blocks[index].block = .thinking(id: id, text: text + piece)
        case .user, .notice, .tool, .compaction: break
        }
    }

    private func setQueue(_ items: [RemoteQueueItem]) {
        queue = items
        let ids = Set(items.map(\.id))
        keptPhotos = keptPhotos.filter { ids.contains($0.key) }
    }

    private func saveToCache() {
        guard let chatID, !isReadOnly else { return }
        cache?.save(chatID: chatID, blocks: blocks)
    }

    // MARK: Commands

    /// Sends a message with optional photos. Returns the reason it was not sent, nil when the Mac took it.
    public func send(_ text: String, photos: [Data]) async -> String? {
        guard photos.count <= Self.photosPerMessage else { return Self.tooManyPhotos }
        let images: [ImageUpload]
        do {
            images = try photos.map { ImageUpload(data: try PhotoPreparer.jpeg(from: $0), typeHint: "image/jpeg") }
        } catch {
            return "Couldn't read that photo."
        }
        do {
            switch try await connection.request(.sendImages(text: text, images: images)) {
            case .refused(let reason): return reason
            case .queued(let itemID):
                if !photos.isEmpty { keptPhotos[itemID] = photos }
                return nil
            default: return nil
            }
        } catch {
            return error.localizedDescription
        }
    }

    /// Hands a queued message to the running reply (the Mac sends the queue instead when nothing is running).
    public func steer(_ itemID: String) async { await command(.steerQueued(itemID: itemID)) }
    public func deleteQueued(_ itemID: String) async { await command(.deleteQueued(itemID: itemID)) }

    /// Takes a queued message back for editing: its text and the photos this phone queued with it. Nil when it is gone,
    /// refused, has pictures this phone does not hold, or has more than fit the box next to the `currentPhotos` already in it
    /// (it stays queued).
    public func pullBack(_ itemID: String, currentPhotos: Int = 0) async -> (text: String, photos: [Data])? {
        guard let item = queue.first(where: { $0.id == itemID }) else { return nil }
        let kept = keptPhotos[itemID] ?? []
        if currentPhotos + item.imageCount > Self.photosPerMessage {
            lastError = Self.tooManyPhotos
            return nil
        }
        if item.imageCount > 0 && kept.isEmpty {
            lastError = Self.hasPictures
            return nil
        }
        do {
            switch try await connection.request(.takeQueued(itemID: itemID)) {
            case .takenMessage(_, let text, _):
                // The Mac has handed the message over, so it is ours now. If the confirm never arrives, the Mac puts the message
                // back when the connection drops: a duplicate is better than a lost message.
                await command(.confirmTaken(itemID: itemID))
                return (text, kept)
            case .refused(let reason):
                lastError = reason
                return nil
            default:
                return nil
            }
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// The tool picture's JPEG, from memory or the Mac (one request per block at a time). Nil when the Mac is too old,
    /// refuses, or is out of reach. Refusals are not cached.
    public func picture(_ blockID: String) async -> Data? {
        guard supportsToolPictures else { return nil }
        if let index = pictureCache.firstIndex(where: { $0.id == blockID }) {
            let entry = pictureCache.remove(at: index)
            pictureCache.append(entry)
            return entry.data
        }
        if let running = pictureFetches[blockID] { return await running.value }
        let epoch = pictureEpoch
        let connection = connection
        let fetch = Task { @MainActor [weak self] () -> Data? in
            guard let self else { return nil }
            var data: Data?
            // Re-check the version here: a reconnect to an older Mac may have landed since the caller's check.
            if self.supportsToolPictures {
                do {
                    if case .picture(_, let jpeg) = try await connection.request(.toolPicture(blockID: blockID)) { data = jpeg }
                } catch {
                    data = nil
                }
            }
            if epoch == self.pictureEpoch {
                self.pictureFetches[blockID] = nil
                if let data { self.remember(data, for: blockID) }
            }
            return data
        }
        pictureFetches[blockID] = fetch
        return await fetch.value
    }

    /// Hides or shows a tool step's picture on every screen. The Mac answers with the changed block; a refusal sets `lastError`.
    public func setPictureHidden(_ blockID: String, hidden: Bool) async {
        guard supportsToolPictures else { return }
        await command(.setPictureHidden(blockID: blockID, hidden: hidden))
    }

    private func remember(_ data: Data, for blockID: String) {
        pictureCache.removeAll { $0.id == blockID }
        pictureCache.append((blockID, data))
        if pictureCache.count > Self.pictureCacheLimit { pictureCache.removeFirst(pictureCache.count - Self.pictureCacheLimit) }
    }

    private func clearPictures() {
        pictureEpoch += 1
        pictureCache = []
        for fetch in pictureFetches.values { fetch.cancel() }
        pictureFetches = [:]
    }

    public func stop() async { await command(.stop) }
    /// Resumes a reply the Mac paused for repeating itself. Only send while `pausedNoticeID` is set: an older Mac can't read it.
    public func continueReply() async { await command(.continueReply) }
    public func rerun() async { await command(.rerun) }
    public func edit(_ blockID: String, _ text: String) async { await command(.edit(blockID: blockID, text: text)) }
    public func approve(_ blockID: String, always: Bool) async { await command(.approve(blockID: blockID, always: always)) }
    public func deny(_ blockID: String) async { await command(.deny(blockID: blockID)) }
    public func editCard(_ edit: CardEdit) async { await command(.editCard(edit)) }

    public func setThinking(_ on: Bool) async {
        if await command(.thinking(on)) { flags.thinking = on }
    }

    /// Loads the page of blocks before the first one shown.
    public func olderBlocks() async {
        guard hasMoreBefore, let first = blocks.first?.block.blockID else { return }
        do {
            switch try await connection.request(.olderBlocks(before: first, count: Self.olderPage)) {
            case .blocks(let older, let more):
                blocks = older + blocks
                hasMoreBefore = more
            case .refused(let text): lastError = text
            default: break
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Sends a command and records a refusal. True when the Mac accepted it.
    @discardableResult
    private func command(_ request: RemoteRequest) async -> Bool {
        do {
            if case .refused(let text) = try await connection.request(request) { lastError = text; return false }
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}

/// A reply under way: at work, or stopped at a call until the person answers.
public enum ReplyState: Equatable, Sendable {
    case running, waitingForYou

    public var words: String {
        switch self {
        case .running: "Reply running"
        case .waitingForYou: "Waiting for you"
        }
    }
}

/// What the compaction row shows: a determinate bar when the Mac sent a fraction, else an indeterminate one.
public struct CompactingRow: Equatable, Sendable {
    public var progress: Double?
    public var isDeterminate: Bool { progress != nil }
    public init(progress: Double?) { self.progress = progress.map { min(1, max(0, $0)) } }
}
