import BismuthWire
import Testing
@testable import BismuthMobileKit

/// A call that waits, in a chat as the Mac sends it: still generating.
@MainActor @Suite struct WaitingCallTests {
    /// The names of the calls that wait.
    static func waiting(_ blocks: [RemoteBlock]) -> [String] {
        blocks.compactMap { block in
            guard case .tool(_, let record) = block.block, record.status == .awaitingApproval else { return nil }
            return record.call.name
        }
    }

    @Test func theFixtureWaitsAsTheMacDoes() {
        let snapshot = PreviewMac.snapshot(PreviewMac.approvalID)
        #expect(snapshot.flags.generating)
        let waiting = Self.waiting(snapshot.blocks)
        #expect(waiting == ["run_shell"])
    }

    @Test func itCanBeAnsweredWhileTheChatIsGenerating() async {
        let connection = PreviewMac.connection()
        await connection.connect()
        let chat = ChatModel(connection: connection)
        #expect(!chat.canAnswerCall)
        await chat.open(PreviewMac.approvalID)
        #expect(chat.flags.generating)
        #expect(Self.waiting(chat.blocks) == ["run_shell"])
        #expect(chat.canAnswerCall)
        connection.disconnect()
    }

    @Test func theFixtureAsksAsTheMacDoes() {
        let reasons = PreviewMac.snapshot(PreviewMac.approvalID).blocks.compactMap { block -> String? in
            if case .tool(_, let record) = block.block { record.askReason } else { nil }
        }
        #expect(reasons == ["Asking because this reply read web content."])
    }

    @Test(arguments: [true, false])
    func theFixtureAnswersWithTheChangedCall(allows: Bool) async throws {
        let connection = PreviewMac.connection()
        await connection.connect()
        let chat = ChatModel(connection: connection)
        await chat.open(PreviewMac.approvalID)
        if allows { await chat.approve("t1", always: false) } else { await chat.deny("t1") }
        for _ in 0..<100 where !Self.waiting(chat.blocks).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let statuses = chat.blocks.compactMap { block -> ToolStatus? in
            if case .tool(_, let record) = block.block { record.status } else { nil }
        }
        #expect(statuses == [allows ? .done : .denied])
        connection.disconnect()
    }

    @Test func theBarSaysWaitingWhileACallWaits() async {
        let connection = PreviewMac.connection()
        await connection.connect()
        let chat = ChatModel(connection: connection)
        await chat.open(PreviewMac.approvalID)
        #expect(chat.replyState == .waitingForYou)
        #expect(chat.replyState?.words == "Waiting for you")
        await chat.open(PreviewMac.runningID)
        #expect(chat.replyState == .running)
        #expect(chat.replyState?.words == "Reply running")
        await chat.open(PreviewMac.codeID)
        #expect(chat.replyState == nil)
        connection.disconnect()
    }
}
