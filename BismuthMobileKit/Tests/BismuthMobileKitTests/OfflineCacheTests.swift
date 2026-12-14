import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor @Suite struct OfflineCacheTests {
    func makeCache() -> (OfflineCache, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
        return (OfflineCache(directory: dir), dir)
    }

    func chat(_ n: Int) -> RemoteChat {
        RemoteChat(id: UUID(), title: "Chat \(n)", updatedAt: Date(timeIntervalSince1970: Double(1_000 - n)), state: .idle, isCurrent: false)
    }

    func block(_ n: Int) -> RemoteBlock { RemoteBlock(block: .user(id: "b\(n)", text: "text \(n)", images: [])) }

    @Test func cacheKeepsTwentyChatsHundredBlocks() {
        let (cache, dir) = makeCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let chats = (0..<25).map(chat)
        cache.save(chats: chats)
        #expect(cache.chats() == chats)
        for chat in chats { cache.save(chatID: chat.id, blocks: (0..<150).map(block)) }
        // The 20 chats opened last keep their blocks, the 5 opened first lost theirs; the list keeps all 25.
        for chat in chats.prefix(5) { #expect(cache.blocks(for: chat.id) == nil) }
        for chat in chats.suffix(20) {
            let kept = cache.blocks(for: chat.id)
            #expect(kept?.count == 100)
            #expect(kept?.first?.block.blockID == "b50")
            #expect(kept?.last?.block.blockID == "b149")
        }
    }

    @Test func cacheClearedOnUnpair() async throws {
        let (cache, dir) = makeCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        cache.save(chats: [chat(1)])
        cache.save(chatID: id, blocks: [block(1)])
        let creds = PhoneCredentials(deviceID: UUID(), key: "k", macName: "Mac",
                                     invite: PairingInvite(host: "h", addresses: [], port: 1, macName: "Mac", code: "c", minVersion: 2, maxVersion: 2))
        let store = MemoryCredentialStore(creds)
        let connection = MacConnection(credentials: store)
        try await connection.unpair(clearing: cache)
        #expect(cache.chats().isEmpty)
        #expect(cache.blocks(for: id) == nil)
        #expect(store.load() == nil)
        #expect(connection.state == .notPaired)
    }

    @Test func cacheFolderIsExcludedFromBackup() throws {
        let (cache, dir) = makeCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        cache.save(chats: [chat(1)])
        let flag = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #expect(flag == true)
        // Still set after more writes.
        cache.save(chatID: UUID(), blocks: [block(1)])
        #expect(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func missingCacheIsEmpty() {
        let (cache, _) = makeCache()
        #expect(cache.chats().isEmpty)
        #expect(cache.blocks(for: UUID()) == nil)
    }

    @Test func removeForgetsOneChat() {
        let (cache, dir) = makeCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let chats = (0..<3).map(chat)
        cache.save(chats: chats)
        for chat in chats { cache.save(chatID: chat.id, blocks: [block(1)]) }
        cache.remove(chatID: chats[1].id)
        #expect(cache.chats() == [chats[0], chats[2]])
        #expect(cache.blocks(for: chats[1].id) == nil)
        #expect(cache.blocks(for: chats[0].id) != nil)
    }
}
