import BismuthWire
import Foundation
import Testing
@testable import BismuthMobileKit

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ScreenModelTests {
    func credentials(_ mac: FakeMac) -> PhoneCredentials {
        PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                         invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                               code: mac.code, minVersion: 2, maxVersion: 2))
    }

    let rows = [RemoteModelRow(id: "a", name: "Alpha", isLoaded: true), RemoteModelRow(id: "b", name: "Beta", isLoaded: false)]

    @Test func switchAsksBeforeStoppingReplies() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let rows = self.rows
        mac.answer = { message in
            switch message.request {
            case .models: .reply(.models(RemoteModels(rows: rows)))
            case .switchModel(_, let stop): .reply(stop ? .ok : .wouldStop(count: 2))
            default: .reply(.ok)
            }
        }
        let connection = MacConnection(credentials: MemoryCredentialStore(credentials(mac)))
        await connection.connect()
        let picker = ModelPickerModel(connection: connection)
        await picker.load()
        #expect(picker.models.rows.count == 2)
        await picker.select(rows[1])
        #expect(picker.pendingStop?.count == 2)
        #expect(!picker.didSwitch)
        await picker.confirm()
        #expect(picker.didSwitch)
        let sent = mac.received.compactMap { message -> Bool? in
            if case .switchModel(let name, let stop) = message.request, name == "Beta" { return stop } else { return nil }
        }
        #expect(sent == [false, true])
    }

    @Test func stopQuestionSingularAndPlural() {
        #expect(ModelPickerModel.stopQuestion(count: 1) == "This stops 1 running reply. Switch anyway?")
        #expect(ModelPickerModel.stopQuestion(count: 3) == "This stops 3 running replies. Switch anyway?")
    }

    @Test func pairingRejectsAnUnreadableLink() async {
        let connection = MacConnection(credentials: MemoryCredentialStore())
        let model = PairingModel(connection: connection, deviceName: "Phone", topic: "t")
        #expect(await model.pair(link: "hello") == false)
        #expect(model.error == "That isn't a Bismuth pairing code.")
    }

    @Test func pairingWithALinkPairs() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        let store = MemoryCredentialStore()
        let connection = MacConnection(credentials: store)
        let model = PairingModel(connection: connection, deviceName: "Phone", topic: "t")
        let link = credentials(mac).invite.link()
        #expect(await model.pair(link: " \(link)\n") == true)
        #expect(store.load()?.macName == mac.macName)
    }

    @Test func staleApprovalNotificationsAreFound() {
        let waiting = UUID(), done = UUID()
        let chats = [RemoteChat(id: waiting, title: "a", updatedAt: .now, state: .awaitingApproval, isCurrent: false),
                     RemoteChat(id: done, title: "b", updatedAt: .now, state: .idle, isCurrent: false)]
        let delivered: [(identifier: String, category: String, userInfo: [AnyHashable: Any])] = [
            ("1", "APPROVAL", ["chat": waiting.uuidString]),
            ("2", "APPROVAL", ["chat": done.uuidString]),
            ("3", "APPROVAL", ["chat": UUID().uuidString]),
            ("4", "APPROVAL", [:]),
            ("5", "OTHER", ["chat": done.uuidString]),
        ]
        #expect(ApprovalCleanup.staleIdentifiers(delivered: delivered, chats: chats) == ["2", "3", "4"])
    }
}

@Suite struct MarkdownSegmentTests {
    @Test func splitsProseAndCode() {
        let text = "Here:\n\n```swift\nlet a = 1\n```\n\nDone."
        #expect(MarkdownSegment.parse(text) == [.prose("Here:"), .code(language: "swift", text: "let a = 1"), .prose("Done.")])
    }

    @Test func unclosedFenceRunsToTheEnd() {
        #expect(MarkdownSegment.parse("```\nabc\ndef") == [.code(language: nil, text: "abc\ndef")])
    }

    @Test func plainTextIsOneSegment() {
        #expect(MarkdownSegment.parse("just **text**") == [.prose("just **text**")])
        #expect(MarkdownSegment.parse("").isEmpty)
    }

    @Test func argumentLinesAreSorted() {
        let call = ToolCall(id: "1", name: "x", arguments: ["b": .number(2), "a": .string("hi")])
        #expect(ToolBlockRecord(call: call, status: .done).argumentLines == ["a: hi", "b: 2"])
    }
}

@Suite struct ComposerLogicTests {
    let commands = [RemoteCommandInfo(name: "model", help: "Switch", takesArgument: true),
                    RemoteCommandInfo(name: "/stop", help: "Stop", takesArgument: false),
                    RemoteCommandInfo(name: "task", help: "Card", takesArgument: false)]

    @Test func slashListsAndFilters() {
        #expect(SlashCommands.matches("/", in: commands).count == 3)
        #expect(SlashCommands.matches("/st", in: commands).map(\.name) == ["/stop"])
        #expect(SlashCommands.matches("/TA", in: commands).map(\.name) == ["task"])
        #expect(SlashCommands.matches("/zzz", in: commands).isEmpty)
    }

    @Test func ordinaryTextAndFinishedCommandsShowNothing() {
        #expect(SlashCommands.matches("hello", in: commands).isEmpty)
        #expect(SlashCommands.matches("/model big", in: commands).isEmpty)
        #expect(SlashCommands.matches("", in: commands).isEmpty)
    }

    @Test func completionAddsSpaceOnlyForArguments() {
        #expect(SlashCommands.completion(for: commands[0]) == "/model ")
        #expect(SlashCommands.completion(for: commands[1]) == "/stop")
    }

    @Test func draftYieldsOnlyChangedEdits() {
        let card = TaskCard(goal: CardLine(text: "G", by: .user), plan: [PlanItem(text: "a", status: .done), PlanItem(text: "b", status: .todo)],
                            now: CardLine(text: "N", by: .model))
        var draft = TaskCardDraft(card)
        #expect(draft.edits(against: card).isEmpty)
        draft.goal = "G2"
        draft.plan = "a\n\n  c  \n"
        draft.next = "X"
        #expect(draft.edits(against: card) == [.goal("G2"), .plan(["a", "c"]), .next("X")])
    }

    @Test func scanGateTakesOneCodeUntilReset() {
        var gate = ScanGate()
        let first = gate.accept()
        let second = gate.accept()
        gate.reset()
        let third = gate.accept()
        #expect(first && !second && third)
    }

    @MainActor @Test func connectionKeepsTheMacsCommands() async throws {
        let mac = try await FakeMac.start()
        defer { mac.stop() }
        mac.commands = commands
        let creds = PhoneCredentials(deviceID: mac.deviceID, key: mac.key, macName: mac.macName,
                                     invite: PairingInvite(host: "127.0.0.1", addresses: [], port: mac.port, macName: mac.macName,
                                                           code: mac.code, minVersion: 2, maxVersion: 2))
        let connection = MacConnection(credentials: MemoryCredentialStore(creds))
        await connection.connect()
        #expect(connection.commands == commands)
    }
}
