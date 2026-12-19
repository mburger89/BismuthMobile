import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ToolPictureModelTests {
    let chatID = UUID()

    func toolBlock(_ id: String, hidden: Bool? = nil) -> RemoteBlock {
        let record = ToolBlockRecord(call: ToolCall(id: "c-\(id)", name: "read_file", arguments: [:]), status: .done,
                                     snapshotFile: "\(id).jpg", pictureHidden: hidden, modelImage: true)
        return RemoteBlock(block: .tool(id: id, record: record))
    }

    func snapshot(_ chat: UUID, blocks: [RemoteBlock] = []) -> RemoteSnapshot {
        RemoteSnapshot(chatID: chat, title: "T", modelName: "M", card: TaskCard(), blocks: blocks, hasMoreBefore: false,
                       flags: RemoteFlags(), permissionLevel: .askFirst, loadLine: nil)
    }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 4))
    }

    /// A model attached to a fake Mac of the given protocol version that answers pictures with `pictureReply`.

    func opened(_ mac: FakeMac, version: Int = 4, blocks: [RemoteBlock] = [],
                pictureReply: @escaping @Sendable (String) -> RemoteReply = { .picture(blockID: $0, jpeg: Data($0.utf8)) }) async -> ChatModel {
        mac.helloVersion = version
        let snap = snapshot(chatID, blocks: blocks)
        mac.answer = { message in
            switch message.request {
            case .attach: .reply(.snapshot(snap))
            case .toolPicture(let id): .reply(pictureReply(id))
            default: .reply(.ok)
            }
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        return model
    }

    func pictureRequests(_ mac: FakeMac) -> [String] {
        mac.received.compactMap { if case .toolPicture(let id) = $0.request { id } else { nil } }
    }

    func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func pictureFetchedOnceAndCached() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        #expect(model.supportsToolPictures)
        let first = await model.picture("b1")
        let second = await model.picture("b1")
        #expect(first == Data("b1".utf8))
        #expect(second == first)
        #expect(pictureRequests(mac) == ["b1"])
    }

    @Test func concurrentCallsShareOneRequest() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        async let a = model.picture("b1")
        async let b = model.picture("b1")
        let (x, y) = await (a, b)
        #expect(x != nil && x == y)
        #expect(pictureRequests(mac) == ["b1"])
    }

    @Test func noPictureRequestOnV3Mac() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, version: 3)
        #expect(!model.supportsToolPictures)
        #expect(await model.picture("b1") == nil)
        await model.setPictureHidden("b1", hidden: true)
        #expect(pictureRequests(mac).isEmpty)
        #expect(!mac.received.contains { if case .setPictureHidden = $0.request { true } else { false } })
    }

    @Test func cacheDropsLeastRecentPast20() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        for i in 0..<20 { _ = await model.picture("p\(i)") }
        _ = await model.picture("p0")          // p0 is now the most recent; p1 the least
        _ = await model.picture("p20")         // evicts p1
        #expect(pictureRequests(mac).count == 21)
        _ = await model.picture("p0")
        #expect(pictureRequests(mac).count == 21, "p0 stayed cached")
        _ = await model.picture("p1")
        #expect(pictureRequests(mac).count == 22, "p1 was dropped")
    }

    @Test func cacheClearedOnChatChange() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        _ = await model.picture("b1")
        await model.open(UUID())
        _ = await model.picture("b1")
        #expect(pictureRequests(mac) == ["b1", "b1"])
    }

    @Test func setPictureHiddenSendsRequest() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        await model.setPictureHidden("b1", hidden: true)
        #expect(mac.received.contains { $0.request == .setPictureHidden(blockID: "b1", hidden: true) })
        #expect(model.lastError == nil)
    }

    @Test func refusedHideSetsLastError() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        mac.answer = { message in
            if case .setPictureHidden = message.request { .reply(.refused("That picture is gone.")) } else { .reply(.ok) }
        }
        await model.setPictureHidden("b1", hidden: false)
        #expect(model.lastError == "That picture is gone.")
    }

    @Test func refusedPictureIsNil() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, pictureReply: { _ in .refused("That picture is gone.") })
        #expect(await model.picture("b1") == nil)
        #expect(await model.picture("b1") == nil)
        #expect(pictureRequests(mac).count == 2, "a refusal is not cached")
    }

    @Test func blockChangedCarriesHiddenState() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, blocks: [toolBlock("b1")])
        mac.send(event: .blockChanged(toolBlock("b1", hidden: true)))
        await eventually("hidden") {
            if case .tool(_, let record) = model.blocks.first?.block { record.pictureHidden == true } else { false }
        }
    }

    /// Drops the Mac's connection and waits for the phone to connect again, now reporting `version`.
    func reconnect(_ mac: FakeMac, _ model: ChatModel, version: Int) async {
        let before = model.pictureRetry
        mac.helloVersion = version
        mac.dropAll()
        await eventually("reconnect") { model.pictureRetry > before }
    }

    @Test func downgradeAfterReconnectSendsNothing() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        #expect(await model.picture("b1") != nil)
        await reconnect(mac, model, version: 3)
        #expect(!model.supportsToolPictures)
        #expect(await model.picture("b2") == nil)
        await model.setPictureHidden("b2", hidden: true)
        #expect(pictureRequests(mac) == ["b1"])
        #expect(!mac.received.contains { if case .setPictureHidden = $0.request { true } else { false } })
    }

    @Test func failedFetchIsAskedAgainAfterReconnect() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        mac.answer = { message in
            if case .toolPicture = message.request { .hold } else { .reply(.ok) }
        }
        let fetch = Task { await model.picture("b1") }
        await eventually("request") { pictureRequests(mac).count == 1 }
        mac.dropAll()
        #expect(await fetch.value == nil, "a transport error gives nil")
        mac.answer = { message in
            if case .toolPicture(let id) = message.request { .reply(.picture(blockID: id, jpeg: Data(id.utf8))) } else { .reply(.ok) }
        }
        await eventually("reconnect") { model.pictureRetry > 0 }
        #expect(await model.picture("b1") == Data("b1".utf8), "nothing was cached by the failure")
        #expect(pictureRequests(mac).count == 2)
    }

    @Test func fetchFinishingAfterChatChangeIsNotCached() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac)
        mac.answer = { message in
            if case .toolPicture = message.request { .hold } else { .reply(.ok) }
        }
        let fetch = Task { await model.picture("b1") }
        await eventually("request") { pictureRequests(mac).count == 1 }
        let held = mac.received.last { if case .toolPicture = $0.request { true } else { false } }!.id
        await model.open(UUID())
        mac.reply(to: held, .picture(blockID: "b1", jpeg: Data("old".utf8)))
        _ = await fetch.value
        mac.answer = { message in
            if case .toolPicture(let id) = message.request { .reply(.picture(blockID: id, jpeg: Data(id.utf8))) } else { .reply(.ok) }
        }
        #expect(await model.picture("b1") == Data("b1".utf8), "the late reply was dropped, not cached")
        #expect(pictureRequests(mac).count == 2)
    }
}
