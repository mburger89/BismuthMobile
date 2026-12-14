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
            reply = .helloPhone(version: RemoteProtocol.version, appVersion: "preview", macName: "Studio Mac", commands: [])
        case .chats: reply = .chats(Self.chats)
        case .open(let id):
            lock.withLock { openChat = id }
            reply = .ok
        case .attach: reply = .snapshot(Self.snapshot(lock.withLock { openChat }))
        default: reply = .ok
        }
        var out = try ServerMessage.reply(id: message.id, reply).encodedLine()
        out.removeLast()
        sink.yield(out)
    }

    // MARK: Canned content

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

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
            let call = ToolCall(id: "call-1", name: "run_command", arguments: ["command": .string("rm -rf build")])
            let record = ToolBlockRecord(call: call, status: .awaitingApproval, askReason: "Deletes files.")
            blocks = [.user(id: "u1", text: "Clean up the build folder.", images: []),
                      .tool(id: "t1", record: record)]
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
        return RemoteSnapshot(chatID: id, title: title, modelName: "Local Model", card: TaskCard(), blocks: blocks.map { RemoteBlock(block: $0) },
                              hasMoreBefore: false, flags: flags, permissionLevel: .askFirst, loadLine: nil)
    }
}
