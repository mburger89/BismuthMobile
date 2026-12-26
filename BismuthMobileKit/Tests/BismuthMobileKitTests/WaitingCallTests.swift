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
}
