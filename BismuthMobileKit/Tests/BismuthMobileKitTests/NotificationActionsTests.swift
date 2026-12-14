import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationActionsTests {
    let chatID = UUID()
    var userInfo: [AnyHashable: Any] { ["chat": chatID.uuidString, "block": "blk-1"] }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 2))
    }

    @Test func allowActionApproves() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore(credentials(mac))
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo, credentials: store)
        #expect(result == .answered)
        let requests = mac.received.map(\.request)
        #expect(requests.contains(.open(chatID: chatID)))
        #expect(requests.contains(.approve(blockID: "blk-1", always: false)))
    }

    @Test func denyActionDenies() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore(credentials(mac))
        let result = await NotificationActions.handle(actionID: NotificationActions.deny, userInfo: userInfo, credentials: store)
        #expect(result == .answered)
        #expect(mac.received.map(\.request).contains(.deny(blockID: "blk-1")))
    }

    @Test func staleApprovalActionClearsNotification() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.answer = { message in
            if case .approve = message.request { return .reply(.line("Already answered.")) }
            return .reply(.ok)
        }
        let store = MemoryCredentialStore(credentials(mac))
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo, credentials: store)
        #expect(result == .alreadyAnswered)
    }

    @Test func unreachableActionReported() async {
        let creds = PhoneCredentials(deviceID: UUID(), key: "k", macName: "Mac",
                                     invite: PairingInvite(host: "h", addresses: [], port: 1, macName: "Mac", code: "c", minVersion: 2, maxVersion: 2))
        let store = MemoryCredentialStore(creds)
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo,
                                                      credentials: store, timeout: .milliseconds(300),
                                                      transport: { DeadTransport() }, clock: RecordingClock())
        #expect(result == .unreachable)
    }

    @Test func unpairedPhoneClearsNotification() async {
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo,
                                                      credentials: MemoryCredentialStore())
        #expect(result == .alreadyAnswered)
    }

    @Test func actionLeavesTheAppsConnectionAlone() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore(credentials(mac))
        let app = MacConnection(credentials: store)
        await app.connect()
        let otherChat = UUID()
        _ = try await app.request(.open(chatID: otherChat))
        var events = app.events.makeAsyncIterator()
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo, credentials: store)
        #expect(result == .answered)
        #expect(app.state == .connected(macName: "Test Mac"))
        // The action ran on a connection of its own (the second hello) and the app's connection never fell behind:
        // the next event it sees is the one sent below, not a .fellBehind.
        #expect(mac.helloCount == 2)
        mac.send(event: .chatListChanged)
        #expect(await events.next() == .chatListChanged)
        // The app's connection is still usable.
        #expect(try await app.request(.stop) == .ok)
        app.disconnect()
    }

    @Test func unreadablePayloadIsTreatedAsStale() async {
        let store = MemoryCredentialStore()
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: [:], credentials: store)
        #expect(result == .alreadyAnswered)
    }
}
