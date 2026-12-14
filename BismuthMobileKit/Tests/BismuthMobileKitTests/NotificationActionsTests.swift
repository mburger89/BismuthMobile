import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct NotificationActionsTests {
    let chatID = UUID()
    var userInfo: [AnyHashable: Any] { ["chatID": chatID.uuidString, "blockID": "blk-1"] }

    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 2))
    }

    @Test func allowActionApproves() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo, connection: connection)
        #expect(result == .answered)
        let requests = mac.received.map(\.request)
        #expect(requests.contains(.open(chatID: chatID)))
        #expect(requests.contains(.approve(blockID: "blk-1", always: false)))
    }

    @Test func denyActionDenies() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        let result = await NotificationActions.handle(actionID: NotificationActions.deny, userInfo: userInfo, connection: connection)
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
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo, connection: connection)
        #expect(result == .alreadyAnswered)
    }

    @Test func unreachableActionReported() async {
        let creds = PhoneCredentials(deviceID: UUID(), key: "k", macName: "Mac",
                                     invite: PairingInvite(host: "h", addresses: [], port: 1, macName: "Mac", code: "c", minVersion: 2, maxVersion: 2))
        let connection = MacConnection(credentials: MemoryCredentialStore(creds), transport: { DeadTransport() }, clock: RecordingClock())
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: userInfo,
                                                      connection: connection, timeout: .milliseconds(300))
        #expect(result == .unreachable)
    }

    @Test func unreadablePayloadIsTreatedAsStale() async {
        let connection = MacConnection(credentials: MemoryCredentialStore())
        let result = await NotificationActions.handle(actionID: NotificationActions.allow, userInfo: [:], connection: connection)
        #expect(result == .alreadyAnswered)
    }
}
