import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QueueModelTests {
    let chatID = UUID()
    /// A tiny valid PNG, so the photo preparer can read it.
    static let photo: Data = {
        Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
    }()

    func item(_ id: String, _ text: String = "t", images: Int = 0, state: QueueItemState = .queued) -> RemoteQueueItem {
        RemoteQueueItem(id: id, text: text, imageCount: images, state: state)
    }

    func snapshot(queue: [RemoteQueueItem]? = nil, generating: Bool = true) -> RemoteSnapshot {
        var flags = RemoteFlags()
        flags.generating = generating
        return RemoteSnapshot(chatID: chatID, title: "T", modelName: "M", card: TaskCard(), blocks: [], hasMoreBefore: false,
                              flags: flags, permissionLevel: .askFirst, loadLine: nil, queue: queue)
    }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 3))
    }

    func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    /// A model attached to a fake Mac of the given version, answering `others` for everything but attach.
    func open(version: Int, queue: [RemoteQueueItem]? = nil,
              others: @escaping @Sendable (RemoteRequest) -> FakeMac.Answer = { _ in .reply(.ok) }) async throws -> (FakeMac, ChatModel) {
        let mac = try await FakeMac.start()
        mac.helloVersion = version
        let snap = snapshot(queue: queue)
        mac.answer = { message in
            if case .attach = message.request { return .reply(.snapshot(snap)) }
            return others(message.request)
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        return (mac, model)
    }

    @Test func sendWhileRunningQueuesOnV3() async throws {
        let (mac, model) = try await open(version: 3) { request in
            if case .sendImages = request { .reply(.queued(itemID: "q1")) } else { .reply(.ok) }
        }
        defer { mac.stop() }
        #expect(model.supportsQueue)
        #expect(await model.send("later", photos: []) == nil)
        #expect(mac.received.contains { if case .sendImages = $0.request { true } else { false } })
    }

    @Test func sendWhileRunningRefusedOnV2() async throws {
        let (mac, model) = try await open(version: 2) { request in
            if case .sendImages = request { .reply(.refused("A reply is running.")) } else { .reply(.ok) }
        }
        defer { mac.stop() }
        #expect(!model.supportsQueue)
        #expect(await model.send("later", photos: []) == "A reply is running.")
    }

    @Test func queueChangedUpdatesQueue() async throws {
        let (mac, model) = try await open(version: 3)
        defer { mac.stop() }
        #expect(model.queue.isEmpty)
        mac.send(event: .queueChanged([item("a"), item("b", state: .steering)]))
        await eventually("queue") { model.queue.map(\.id) == ["a", "b"] }
        mac.send(event: .queueChanged([]))
        await eventually("empty") { model.queue.isEmpty }
    }

    @Test func compactingRowUsesProgress() async throws {
        let (mac, model) = try await open(version: 3)
        defer { mac.stop() }
        #expect(model.compactingRow == nil)
        mac.send(event: .flagsChanged(RemoteFlags(compacting: true)))
        await eventually("indeterminate") { model.compactingRow == CompactingRow(progress: nil) }
        #expect(model.compactingRow?.isDeterminate == false)
        mac.send(event: .flagsChanged(RemoteFlags(compacting: true, compactionProgress: 0.35)))
        await eventually("determinate") { model.compactingRow?.progress == 0.35 }
        #expect(model.compactingRow?.isDeterminate == true)
        mac.send(event: .flagsChanged(RemoteFlags()))
        await eventually("gone") { model.compactingRow == nil }
    }

    @Test func snapshotQueueApplied() async throws {
        let (mac, model) = try await open(version: 3, queue: [item("a", "first")])
        defer { mac.stop() }
        #expect(model.queue == [item("a", "first")])
    }

    @Test func pullBackOwnPhotosConfirms() async throws {
        let (mac, model) = try await open(version: 3, queue: nil) { request in
            switch request {
            case .sendImages: .reply(.queued(itemID: "q1"))
            case .takeQueued: .reply(.takenMessage(itemID: "q1", text: "look", imageCount: 1))
            default: .reply(.ok)
            }
        }
        defer { mac.stop() }
        #expect(await model.send("look", photos: [Self.photo]) == nil)
        mac.send(event: .queueChanged([item("q1", "look", images: 1)]))
        await eventually("queue") { model.queue.count == 1 }
        let pulled = await model.pullBack("q1")
        #expect(pulled?.text == "look")
        #expect(pulled?.photos == [Self.photo])
        let kinds = mac.received.compactMap { message -> String? in
            switch message.request {
            case .takeQueued: "take"
            case .confirmTaken(let id): "confirm \(id)"
            default: nil
            }
        }
        #expect(kinds == ["take", "confirm q1"])
    }

    @Test func pullBackKeepsTheMessageWhenTheConfirmFails() async throws {
        let (mac, model) = try await open(version: 3, queue: nil) { request in
            switch request {
            case .sendImages: .reply(.queued(itemID: "q1"))
            case .takeQueued: .reply(.takenMessage(itemID: "q1", text: "look", imageCount: 1))
            case .confirmTaken: .reply(.refused("The Mac could not confirm."))
            default: .reply(.ok)
            }
        }
        defer { mac.stop() }
        #expect(await model.send("look", photos: [Self.photo]) == nil)
        mac.send(event: .queueChanged([item("q1", "look", images: 1)]))
        await eventually("queue") { model.queue.count == 1 }
        let pulled = await model.pullBack("q1")
        #expect(pulled?.text == "look")
        #expect(pulled?.photos == [Self.photo])
    }

    @Test func pullBackKeepsTheMessageWhenTheConfirmGetsNoAnswer() async throws {
        let (mac, model) = try await open(version: 3, queue: nil) { request in
            switch request {
            case .sendImages: .reply(.queued(itemID: "q1"))
            case .takeQueued: .reply(.takenMessage(itemID: "q1", text: "look", imageCount: 0))
            case .confirmTaken: .reply(.unknown)
            default: .reply(.ok)
            }
        }
        defer { mac.stop() }
        mac.send(event: .queueChanged([item("q1", "look")]))
        await eventually("queue") { model.queue.count == 1 }
        let pulled = await model.pullBack("q1")
        #expect(pulled?.text == "look")
    }

    @Test func pullBackOverTheBoxLimitRefusesAndTakesNothing() async throws {
        let (mac, model) = try await open(version: 3, queue: nil) { request in
            if case .sendImages = request { .reply(.queued(itemID: "q1")) } else { .reply(.ok) }
        }
        defer { mac.stop() }
        #expect(await model.send("look", photos: [Self.photo, Self.photo]) == nil)
        mac.send(event: .queueChanged([item("q1", "look", images: 2)]))
        await eventually("queue") { model.queue.count == 1 }
        #expect(await model.pullBack("q1", currentPhotos: 7) == nil)
        #expect(model.lastError == "Up to 8 images per message.")
        #expect(!mac.received.contains { if case .takeQueued = $0.request { true } else { false } })
        #expect(model.queue.count == 1)
    }

    @Test func reopeningTheSameChatKeepsKeptPhotos() async throws {
        let (mac, model) = try await open(version: 3, queue: nil) { request in
            if case .sendImages = request { .reply(.queued(itemID: "q1")) } else { .reply(.ok) }
        }
        defer { mac.stop() }
        #expect(await model.send("look", photos: [Self.photo]) == nil)
        mac.send(event: .queueChanged([item("q1", "look", images: 1)]))
        await eventually("queue") { model.queue.count == 1 }
        let snap = snapshot(queue: [item("q1", "look", images: 1)])
        mac.answer = { message in
            if case .attach = message.request { return .reply(.snapshot(snap)) }
            if case .takeQueued = message.request { return .reply(.takenMessage(itemID: "q1", text: "look", imageCount: 1)) }
            return .reply(.ok)
        }
        await model.open(chatID)
        let pulled = await model.pullBack("q1")
        #expect(pulled?.photos == [Self.photo])
    }

    @Test func pullBackForeignImagesRefusesLocally() async throws {
        let (mac, model) = try await open(version: 3, queue: [item("x", "pic", images: 2)])
        defer { mac.stop() }
        #expect(await model.pullBack("x") == nil)
        #expect(model.lastError == "Has pictures — edit it on the Mac")
        #expect(!mac.received.contains { if case .takeQueued = $0.request { true } else { false } })
    }

    @Test func steerSendsRequest() async throws {
        let (mac, model) = try await open(version: 3, queue: [item("a")])
        defer { mac.stop() }
        await model.steer("a")
        #expect(mac.received.contains { $0.request == .steerQueued(itemID: "a") })
    }

    @Test func deleteSendsRequest() async throws {
        let (mac, model) = try await open(version: 3, queue: [item("a")])
        defer { mac.stop() }
        await model.deleteQueued("a")
        #expect(mac.received.contains { $0.request == .deleteQueued(itemID: "a") })
    }

    @Test func keptPhotosDroppedWhenItemLeaves() async throws {
        let (mac, model) = try await open(version: 3) { request in
            if case .sendImages = request { .reply(.queued(itemID: "q1")) } else { .reply(.ok) }
        }
        defer { mac.stop() }
        #expect(await model.send("look", photos: [Self.photo]) == nil)
        mac.send(event: .queueChanged([item("q1", "look", images: 1)]))
        await eventually("queued") { model.queue.count == 1 }
        mac.send(event: .queueChanged([]))
        await eventually("left") { model.queue.isEmpty }
        // Gone from the queue; a later item with the same id and pictures is no longer ours.
        mac.send(event: .queueChanged([item("q1", "look", images: 1)]))
        await eventually("back") { model.queue.count == 1 }
        #expect(await model.pullBack("q1") == nil)
        #expect(model.lastError == "Has pictures — edit it on the Mac")
    }

    @Test func openingAnotherChatClearsQueue() async throws {
        let (mac, model) = try await open(version: 3, queue: [item("a", "first")])
        defer { mac.stop() }
        #expect(model.queue.count == 1)
        let other = UUID()
        var changed = snapshot(queue: nil)
        changed.chatID = other
        let snap = changed
        mac.answer = { message in
            if case .attach = message.request { return .reply(.snapshot(snap)) }
            return .reply(.ok)
        }
        await model.open(other)
        #expect(model.queue.isEmpty)
    }
}
