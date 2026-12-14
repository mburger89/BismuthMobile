import BismuthWire
import Foundation

/// What the phone keeps of the Mac for reading offline: the whole chat list and the last blocks of the 20 most recently opened chats.
/// Files are readable only while the phone is unlocked.
public struct OfflineCache: Sendable {
    /// How many chats keep their blocks.
    public static let maxChats = 20
    public static let maxBlocks = 100

    private let directory: URL

    public init(directory: URL) { self.directory = directory }

    private var chatsFile: URL { directory.appendingPathComponent("chats.json") }
    private var indexFile: URL { directory.appendingPathComponent("index.json") }
    private func blocksFile(_ id: UUID) -> URL { directory.appendingPathComponent("blocks-\(id.uuidString).json") }

    public func save(chats: [RemoteChat]) {
        write(chats, to: chatsFile)
    }

    public func save(chatID: UUID, blocks: [RemoteBlock]) {
        write(Array(blocks.suffix(Self.maxBlocks)), to: blocksFile(chatID))
        var index = (read([UUID].self, from: indexFile) ?? []).filter { $0 != chatID }
        index.insert(chatID, at: 0)
        for dropped in index.dropFirst(Self.maxChats) { try? FileManager.default.removeItem(at: blocksFile(dropped)) }
        write(Array(index.prefix(Self.maxChats)), to: indexFile)
    }

    /// Forgets one chat's blocks and its place in the list.
    public func remove(chatID: UUID) {
        try? FileManager.default.removeItem(at: blocksFile(chatID))
        write(chats().filter { $0.id != chatID }, to: chatsFile)
        write((read([UUID].self, from: indexFile) ?? []).filter { $0 != chatID }, to: indexFile)
    }

    public func chats() -> [RemoteChat] { read([RemoteChat].self, from: chatsFile) ?? [] }

    public func blocks(for chatID: UUID) -> [RemoteBlock]? { read([RemoteBlock].self, from: blocksFile(chatID)) }

    public func clear() { try? FileManager.default.removeItem(at: directory) }

    private func write<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? RemoteProtocol.makeEncoder().encode(value) else { return }
        prepareDirectory()
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// Creates the cache folder, kept out of iCloud and device backups: chats must not leave the phone that way.
    private func prepareDirectory() {
        let fm = FileManager.default
        var folder = directory
        let existed = fm.fileExists(atPath: folder.path)
        if !existed { try? fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        guard !existed || (try? folder.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup != true else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? RemoteProtocol.makeDecoder().decode(type, from: data)
    }
}
