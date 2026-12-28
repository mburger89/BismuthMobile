import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

final class SnapshotBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: RemoteSnapshot
    init(_ value: RemoteSnapshot) { _value = value }
    var value: RemoteSnapshot { get { lock.withLock { _value } } set { lock.withLock { _value = newValue } } }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ChatModelTests {
    let chatID = UUID()

    nonisolated func user(_ id: String, _ text: String = "hi") -> RemoteBlock { RemoteBlock(block: .user(id: id, text: text, images: [])) }
    nonisolated func assistant(_ id: String, _ text: String) -> RemoteBlock {
        RemoteBlock(block: .assistant(id: id, text: text, modelName: "M"))
    }

    nonisolated func snapshot(_ blocks: [RemoteBlock], more: Bool = false) -> RemoteSnapshot {
        RemoteSnapshot(chatID: chatID, title: "Title", modelName: "M", card: TaskCard(), blocks: blocks, hasMoreBefore: more,
                       flags: RemoteFlags(), permissionLevel: .askFirst, loadLine: nil)
    }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 2))
    }

    func serve(_ mac: FakeMac, _ box: SnapshotBox) {
        mac.answer = { message in
            switch message.request {
            case .attach: .reply(.snapshot(box.value))
            default: .reply(.ok)
            }
        }
    }

    func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    func tempCache() -> (OfflineCache, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)")
        return (OfflineCache(directory: dir), dir)
    }

    @Test func snapshotThenEventsBuildTranscript() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        serve(mac, SnapshotBox(snapshot([user("u1"), assistant("a1", "Hel")])))
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        #expect(model.blocks == [user("u1"), assistant("a1", "Hel")])
        #expect(model.title == "Title")
        #expect(!model.isReadOnly)

        mac.send(event: .textAppended(blockID: "a1", text: "lo"))
        mac.send(event: .blockAppended(assistant("a2", "next")))
        mac.send(event: .blockChanged(assistant("a2", "next, changed")))
        mac.send(event: .cardChanged(TaskCard(goal: CardLine(text: "Goal", by: .user))))
        mac.send(event: .flagsChanged(RemoteFlags(generating: true)))
        mac.send(event: .blockAppended(user("u2")))
        mac.send(event: .blockRemoved("u2"))
        mac.send(event: .blockAppended(user("u3")))
        mac.send(event: .blocksTruncated(after: "a2"))
        mac.sendRaw(#"{"event":{"somethingNew":{}}}"#)
        mac.send(event: .blockAppended(user("u4")))
        await eventually("u4") { model.blocks.last?.block.blockID == "u4" }
        #expect(model.blocks.map(\.block.blockID) == ["u1", "a1", "a2", "u4"])
        #expect(model.blocks[1] == assistant("a1", "Hello"))
        #expect(model.blocks[2] == assistant("a2", "next, changed"))
        #expect(model.card.goal?.text == "Goal")
        #expect(model.flags.generating)

        mac.send(event: .blocksTruncated(after: nil))
        await eventually("truncated") { model.blocks.isEmpty }
        connection.disconnect()
    }

    @Test func aCallCannotBeAnsweredWhileTheMacIsOutOfReach() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        serve(mac, SnapshotBox(snapshot([user("u1")])))
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        #expect(model.canAnswerCall)
        mac.dropAll()
        await eventually("off while out of reach") { !model.canAnswerCall }
        await eventually("back with the connection") { model.canAnswerCall }
        connection.disconnect()
    }

    @Test func fellBehindReattaches() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let box = SnapshotBox(snapshot([user("u1")]))
        serve(mac, box)
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        #expect(model.blocks == [user("u1")])
        box.value = snapshot([user("u1"), assistant("a1", "while you were away")])
        mac.dropAll()
        await eventually("fresh snapshot") { model.blocks.count == 2 }
        #expect(!model.isReadOnly)
        let opens = mac.received.filter { $0.request == .open(chatID: chatID) }.count
        let attaches = mac.received.filter { if case .attach = $0.request { true } else { false } }.count
        #expect(opens == 2)
        #expect(attaches == 2)
        connection.disconnect()
    }

    @Test func chatOpenedBeforeTheFirstConnectionGoesLiveWhenItComesUp() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        serve(mac, SnapshotBox(snapshot([user("u1"), assistant("a1", "live")])))
        let (cache, dir) = tempCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.save(chatID: chatID, blocks: [user("u1")])
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        let model = ChatModel(connection: connection, cache: cache)
        // A cold launch from a notification: the chat opens before any connection exists.
        await model.open(chatID)
        #expect(model.isReadOnly)
        #expect(model.blocks == [user("u1")])
        #expect(model.lastError != nil)
        await connection.connect()
        await model.reattachIfNeeded()
        #expect(!model.isReadOnly)
        #expect(model.blocks == [user("u1"), assistant("a1", "live")])
        // A live chat is left alone.
        let attaches = mac.received.filter { if case .attach = $0.request { true } else { false } }.count
        await model.reattachIfNeeded()
        #expect(mac.received.filter { if case .attach = $0.request { true } else { false } }.count == attaches)
        connection.disconnect()
    }

    @Test func newChatAskedForWhileOfflineIsMadeWhenTheConnectionComesUp() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        serve(mac, SnapshotBox(snapshot([])))
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        let model = ChatModel(connection: connection)
        await model.open(nil)
        #expect(model.isReadOnly)
        await connection.connect()
        await model.reattachIfNeeded()
        #expect(!model.isReadOnly)
        #expect(mac.received.contains { $0.request == .newChat })
        connection.disconnect()
    }

    @Test func followsChatSwitchedFromTheMac() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let box = SnapshotBox(snapshot([user("u1")]))
        serve(mac, box)
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        var switchedTo: [UUID] = []
        var listChanges = 0
        model.onChatSwitched = { switchedTo.append($0) }
        model.onChatListChanged = { listChanges += 1 }
        await model.open(chatID)
        let newID = UUID()
        box.value = RemoteSnapshot(chatID: newID, title: "Fresh", modelName: "M", card: TaskCard(), blocks: [assistant("a9", "new chat")],
                                   hasMoreBefore: false, flags: RemoteFlags(), permissionLevel: .askFirst, loadLine: nil)
        mac.send(event: .chatSwitched(chatID: newID, title: "Fresh"))
        await eventually("new chat shown") { model.chatID == newID && model.blocks == [assistant("a9", "new chat")] }
        #expect(model.title == "Fresh")
        #expect(!model.isReadOnly)
        #expect(switchedTo == [newID])
        #expect(listChanges == 1)
        #expect(mac.received.contains { $0.request == .open(chatID: newID) })
        // The same chat again changes nothing.
        mac.send(event: .chatSwitched(chatID: newID, title: "Fresh"))
        await eventually("list refreshed again") { listChanges == 2 }
        #expect(switchedTo == [newID])
        connection.disconnect()
    }

    @Test func offlineShowsCacheReadOnly() async {
        let (cache, dir) = tempCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.save(chatID: chatID, blocks: [user("u1"), assistant("a1", "cached")])
        let creds = PhoneCredentials(deviceID: UUID(), key: "k", macName: "Mac",
                                     invite: PairingInvite(host: "h", addresses: [], port: 1, macName: "Mac", code: "c", minVersion: 2, maxVersion: 2))
        let connection = MacConnection(credentials: MemoryCredentialStore(creds), transport: { DeadTransport() })
        let model = ChatModel(connection: connection, cache: cache)
        await model.open(chatID)
        #expect(model.blocks == [user("u1"), assistant("a1", "cached")])
        #expect(model.isReadOnly)
        #expect(model.lastError != nil)
        #expect(await model.send("hello", photos: []) != nil)
    }

    @Test func snapshotIsCachedForOffline() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let (cache, dir) = tempCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        serve(mac, SnapshotBox(snapshot([user("u1")])))
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        await ChatModel(connection: connection, cache: cache).open(chatID)
        #expect(cache.blocks(for: chatID) == [user("u1")])
        connection.disconnect()
    }

    @Test func sendRunningRefusalSurfaced() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { message in
            if case .sendImages = message.request { return .reply(.refused("A reply is still running — /stop first.")) }
            return .reply(.ok)
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        #expect(await model.send("hi", photos: []) == "A reply is still running — /stop first.")
        connection.disconnect()
    }

    @Test func tooManyPhotosRefusedBeforeSending() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        let reason = await model.send("hi", photos: Array(repeating: Data("x".utf8), count: 9))
        #expect(reason == "Up to 8 images per message.")
        #expect(!mac.received.contains { if case .sendImages = $0.request { true } else { false } })
        connection.disconnect()
    }

    @Test func deleteRemovesCachedChat() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let (cache, dir) = tempCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        cache.save(chatID: chatID, blocks: [user("u1")])
        mac.answer = { message in message.request == .chats ? .reply(.chats([])) : .reply(.ok) }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let list = ChatListModel(connection: connection, cache: cache)
        await list.delete(chatID)
        #expect(cache.blocks(for: chatID) == nil)
        connection.disconnect()
    }

    @Test func sendAcceptedReturnsNil() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        #expect(await model.send("hi", photos: []) == nil)
        #expect(mac.received.contains { $0.request == .sendImages(text: "hi", images: []) })
        connection.disconnect()
    }

    @Test func olderBlocksArePrepended() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { message in
            switch message.request {
            case .attach: .reply(.snapshot(snapshot([user("u3")], more: true)))
            case .olderBlocks(let before, _): .reply(before == "u3" ? .blocks([user("u1"), user("u2")], hasMoreBefore: false) : .refused("?"))
            default: .reply(.ok)
            }
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        #expect(model.hasMoreBefore)
        await model.olderBlocks()
        #expect(model.blocks.map(\.block.blockID) == ["u1", "u2", "u3"])
        #expect(!model.hasMoreBefore)
        connection.disconnect()
    }

    @Test func chatListRefreshesAndFallsBackToCache() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let (cache, dir) = tempCache()
        defer { try? FileManager.default.removeItem(at: dir) }
        let row = RemoteChat(id: chatID, title: "One", updatedAt: Date(timeIntervalSince1970: 5), state: .generating, isCurrent: false)
        mac.answer = { message in message.request == .chats ? .reply(.chats([row])) : .reply(.ok) }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let list = ChatListModel(connection: connection, cache: cache)
        await list.refresh()
        #expect(list.chats == [row])
        #expect(!list.isOffline)
        await list.stop(chatID)
        #expect(mac.received.contains { $0.request == .stopChat(chatID: chatID) })
        connection.disconnect()
        let offline = ChatListModel(connection: connection, cache: cache)
        await offline.refresh()
        #expect(offline.chats == [row])
        #expect(offline.isOffline)
    }
}
