import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StatusModelTests {
    let chatID = UUID()

    nonisolated func snapshot(modelName: String? = "M", flags: RemoteFlags = RemoteFlags()) -> RemoteSnapshot {
        RemoteSnapshot(chatID: chatID, title: "Title", modelName: modelName, card: TaskCard(), blocks: [], hasMoreBefore: false,
                       flags: flags, permissionLevel: .askFirst, loadLine: nil)
    }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 2))
    }

    func opened(_ mac: FakeMac, _ snap: RemoteSnapshot) async -> ChatModel {
        mac.answer = { message in
            switch message.request {
            case .attach: .reply(.snapshot(snap))
            default: .reply(.ok)
            }
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let model = ChatModel(connection: connection)
        await model.open(chatID)
        return model
    }

    func eventually(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "timed out waiting for \(what)")
    }

    @Test func statusComesFromFlags() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot())
        #expect(model.status == ChatStatus(modelName: "M"))
        mac.send(event: .flagsChanged(RemoteFlags(modelName: "M", contextPercent: 42, tokensPerSecond: 38)))
        await eventually("status") { model.status.contextPercent == 42 }
        #expect(model.status == ChatStatus(modelName: "M", contextPercent: 42, tokensPerSecond: 38))
    }

    @Test func snapshotNameIsTheFallback() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(modelName: "Snap", flags: RemoteFlags(contextPercent: 10)))
        #expect(model.status == ChatStatus(modelName: "Snap", contextPercent: 10))
    }

    @Test func flagsModelNameUpdatesModelName() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot())
        #expect(model.modelName == "M")
        mac.send(event: .flagsChanged(RemoteFlags(modelName: "Other")))
        await eventually("model name") { model.modelName == "Other" }
        #expect(model.status.modelName == "Other")
    }

    @Test func olderMacShowsOnlyModel() async throws {
        // An older Mac's flags carry none of the new keys: nil optionals are omitted by the synthesized encoder.
        let json = String(decoding: try JSONEncoder().encode(RemoteFlags()), as: UTF8.self)
        #expect(!json.contains("modelName") && !json.contains("contextPercent") && !json.contains("tokensPerSecond"))
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(modelName: "Old"))
        mac.send(event: .flagsChanged(RemoteFlags(generating: true)))
        await eventually("flags") { model.flags.generating }
        #expect(model.status.isMeasured == false)
        #expect(model.status.modelName == "Old")
    }

    @Test func openingAnotherChatDropsThePreviousFigures() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(flags: RemoteFlags(modelName: "M", contextPercent: 42, tokensPerSecond: 38)))
        #expect(model.status.isMeasured)
        // The Mac does not send a snapshot for the second chat.
        mac.answer = { message in
            switch message.request {
            case .attach: .reply(.refused("not now"))
            default: .reply(.ok)
            }
        }
        await model.open(UUID())
        #expect(model.status.isMeasured == false)
        #expect(model.status.modelName == "M")
    }
}
