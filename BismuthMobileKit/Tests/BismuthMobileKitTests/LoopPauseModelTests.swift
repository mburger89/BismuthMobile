import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LoopPauseModelTests {
    let chatID = UUID()

    nonisolated func snapshot(flags: RemoteFlags = RemoteFlags()) -> RemoteSnapshot {
        RemoteSnapshot(chatID: chatID, title: "Title", modelName: "M", card: TaskCard(), blocks: [], hasMoreBefore: false,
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

    @Test func pausedNoticeComesFromFlags() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot())
        #expect(model.pausedNoticeID == nil)
        mac.send(event: .flagsChanged(RemoteFlags(pausedNoticeID: "n7")))
        await eventually("pause") { model.pausedNoticeID == "n7" }
        mac.send(event: .flagsChanged(RemoteFlags()))
        await eventually("resume") { model.pausedNoticeID == nil }
    }

    @Test func continueSendsTheRequest() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(flags: RemoteFlags(pausedNoticeID: "n7")))
        await model.continueReply()
        #expect(mac.received.contains { if case .continueReply = $0.request { true } else { false } })
    }

    @Test func stopWhilePausedSendsStop() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(flags: RemoteFlags(pausedNoticeID: "n7")))
        await model.stop()
        #expect(mac.received.contains { if case .stop = $0.request { true } else { false } })
    }

    @Test func pauseButtonsEnabledWhileGenerating() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(flags: RemoteFlags(generating: true, pausedNoticeID: "n1")))
        #expect(model.flags.generating)
        #expect(!model.isReadOnly)
        #expect(model.pausedNoticeID == "n1")
        #expect(model.canAnswerPause)
    }

    @Test func switchingChatClearsThePause() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot(flags: RemoteFlags(pausedNoticeID: "n7")))
        #expect(model.pausedNoticeID == "n7")
        let other = UUID()
        let fresh = RemoteSnapshot(chatID: other, title: "Other", modelName: "M", card: TaskCard(), blocks: [], hasMoreBefore: false,
                                   flags: RemoteFlags(), permissionLevel: .askFirst, loadLine: nil)
        mac.answer = { message in
            if case .attach = message.request { .reply(.snapshot(fresh)) } else { .reply(.ok) }
        }
        await model.open(other)
        #expect(model.pausedNoticeID == nil)
    }

    @Test func olderMacNeverPauses() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let model = await opened(mac, snapshot())
        mac.send(event: .flagsChanged(RemoteFlags(generating: true)))
        await eventually("flags") { model.flags.generating }
        #expect(model.pausedNoticeID == nil)
    }
}
