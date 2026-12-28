import BismuthWire
import Foundation

/// A pretend Mac that lives in memory, for SwiftUI previews and simulator screenshots (launch argument `-preview-mac`).
/// It greets, lists three chats (one running, one waiting for approval, one with thinking, a tool call and code) and
/// answers everything else with ok.
public final class PreviewMac: LineTransport, @unchecked Sendable {
    public static let runningID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    public static let approvalID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    public static let codeID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A3")!

    public static let credentials = PhoneCredentials(
        deviceID: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, key: "preview", macName: "Studio Mac",
        invite: PairingInvite(host: "preview.local", addresses: [], port: 1, macName: "Studio Mac", code: "000000",
                              minVersion: 2, maxVersion: 2))

    /// A connection to a `PreviewMac`, already paired.
    @MainActor
    public static func connection() -> MacConnection {
        MacConnection(credentials: MemoryCredentialStore(credentials), transport: { PreviewMac() })
    }

    public let lines: AsyncThrowingStream<Data, Error>
    private let sink: AsyncThrowingStream<Data, Error>.Continuation
    private let lock = NSLock()
    private var openChat = PreviewMac.runningID

    public init() { (lines, sink) = AsyncThrowingStream<Data, Error>.makeStream() }

    public func connect(host: String, port: UInt16) async throws {}
    public func close() { sink.finish() }

    public func send(_ line: Data) async throws {
        guard let message = try? RemoteProtocol.makeDecoder().decode(ClientMessage.self, from: line) else { return }
        let reply: RemoteReply
        switch message.request {
        case .helloPhone, .pair:
            reply = .helloPhone(version: RemoteProtocol.version, appVersion: "preview", macName: "Studio Mac", commands: [
                RemoteCommandInfo(name: "task", help: "Show the task card", takesArgument: false),
                RemoteCommandInfo(name: "model", help: "Switch the model", takesArgument: true),
                RemoteCommandInfo(name: "stop", help: "Stop the running reply", takesArgument: false),
                RemoteCommandInfo(name: "thinking", help: "Turn thinking on or off", takesArgument: true)])
        case .chats: reply = .chats(Self.chats)
        case .open(let id):
            lock.withLock { openChat = id }
            reply = .ok
        case .attach: reply = .snapshot(Self.snapshot(lock.withLock { openChat }))
        case .models:
            reply = .models(RemoteModels(rows: [RemoteModelRow(id: "local", name: "Local Model", badge: "Loaded", isLoaded: true),
                                               RemoteModelRow(id: "big", name: "Big Model", badge: "Slow", isLoaded: false),
                                               RemoteModelRow(id: "huge", name: "Huge Model", disabledReason: "Needs more memory.", isLoaded: false)],
                                       loadLine: "Local Model loaded"))
        case .switchModel(_, let stopRunning): reply = stopRunning ? .ok : .wouldStop(count: 1)
        default: reply = .ok
        }
        var out = try ServerMessage.reply(id: message.id, reply).encodedLine()
        out.removeLast()
        sink.yield(out)
        switch message.request {
        case .approve(let blockID, _): try answer(blockID, .done)
        case .deny(let blockID): try answer(blockID, .denied)
        default: break
        }
    }

    /// As the Mac does after an answer: the call again, with how it went.
    private func answer(_ blockID: String, _ status: ToolStatus) throws {
        guard blockID == Self.waitingID else { return }
        var record = Self.waitingRecord()
        record.status = status
        let block = RemoteBlock(block: .tool(id: blockID, record: record))
        var out = try ServerMessage.event(.blockChanged(block)).encodedLine()
        out.removeLast()
        sink.yield(out)
    }

    // MARK: Canned content

    static var now: Date { Date() }

    private static let waitingID = "t1"

    /// The call of the approval chat, with a reason the Mac gives.
    static func waitingRecord() -> ToolBlockRecord {
        let call = ToolCall(id: "call-1", name: "run_shell", arguments: ["command": .string("rm -rf build")])
        return ToolBlockRecord(call: call, status: .awaitingApproval,
                               askReason: "Asking because this reply read web content.")
    }

    static var chats: [RemoteChat] {
        [RemoteChat(id: runningID, title: "Refactor the importer", updatedAt: now, state: .generating, isCurrent: true),
         RemoteChat(id: approvalID, title: "Clean up the build folder", updatedAt: now.addingTimeInterval(-600),
                    state: .awaitingApproval, isCurrent: false),
         RemoteChat(id: codeID, title: "Debounce in Swift", updatedAt: now.addingTimeInterval(-86_400), state: .idle,
                    isCurrent: false)]
    }

    static func snapshot(_ id: UUID) -> RemoteSnapshot {
        let title = chats.first { $0.id == id }?.title ?? "Chat"
        var flags = RemoteFlags()
        var blocks: [StoredBlock]
        switch id {
        case approvalID:
            // The Mac goes on generating while it waits for the answer.
            flags.generating = true
            blocks = [.user(id: "u1", text: "Clean up the build folder.", images: []),
                      .tool(id: waitingID, record: waitingRecord())]
        case codeID:
            let call = ToolCall(id: "call-2", name: "read_file", arguments: ["path": .string("Debounce.swift")])
            let record = ToolBlockRecord(call: call, status: .done, result: "struct Debounce {}")
            blocks = [.user(id: "u1", text: "How do I debounce a value in Swift?", images: []),
                      .thinking(id: "k1", text: "They want a small, reusable helper. An actor keeps it safe."),
                      .tool(id: "t1", record: record),
                      .assistant(id: "a1", text: "Here is a small helper:\n\n```swift\nactor Debouncer {\n    private var task: Task<Void, Never>?\n    func call(after delay: Duration, _ work: @escaping @Sendable () -> Void) {\n        task?.cancel()\n        task = Task { try? await Task.sleep(for: delay); work() }\n    }\n}\n```\n\nCall it on every change.",
                                 modelName: "Local Model")]
        default:
            flags.generating = true
            blocks = [.user(id: "u1", text: "Split the importer into a parser and a writer.", images: []),
                      .assistant(id: "a1", text: "I'll start by reading the importer and finding where parsing and writing meet", modelName: "Local Model")]
        }
        let card = id == runningID
            ? TaskCard(goal: CardLine(text: "Split the importer into a parser and a writer", by: .user),
                       plan: [PlanItem(text: "Read the importer", status: .done), PlanItem(text: "Extract the parser", status: .doing),
                              PlanItem(text: "Extract the writer", status: .todo)],
                       now: CardLine(text: "Reading where parsing and writing meet", by: .model),
                       next: CardLine(text: "Move the parsing into its own file", by: .model),
                       decisions: [CardLine(text: "Keep the public API unchanged", by: .user)])
            : TaskCard()
        return RemoteSnapshot(chatID: id, title: title, modelName: "Local Model", card: card, blocks: blocks.map { RemoteBlock(block: $0) },
                              hasMoreBefore: false, flags: flags, permissionLevel: .askFirst, loadLine: nil)
    }
}
