import BismuthWire
import Foundation

public enum ActionResult: Equatable, Sendable {
    /// The Mac took the answer.
    case answered
    /// Another device answered first, or the approval no longer exists: the notification is stale.
    case alreadyAnswered
    /// The Mac could not be reached in time.
    case unreachable
}

/// The Allow and Deny buttons on an approval notification. The push payload carries `chatID` and `blockID`.
public enum NotificationActions {
    public static let category = "APPROVAL"
    public static let allow = "ALLOW"
    public static let deny = "DENY"
    public static let chatIDKey = "chatID"
    public static let blockIDKey = "blockID"
    static let alreadyAnsweredLine = "Already answered."

    /// Connects (waiting at most `timeout`), opens the chat for this connection and sends the answer. A connection this
    /// call opened is closed again. A payload or action this build cannot read counts as `.alreadyAnswered`, so the
    /// notification is cleared rather than left to be tapped again.
    @MainActor
    public static func handle(actionID: String, userInfo: [AnyHashable: Any], connection: MacConnection,
                              timeout: Duration = .seconds(10)) async -> ActionResult {
        guard actionID == allow || actionID == deny,
              let chatText = userInfo[chatIDKey] as? String, let chatID = UUID(uuidString: chatText),
              let blockID = userInfo[blockIDKey] as? String else { return .alreadyAnswered }
        var opened = false
        if case .connected = connection.state {} else {
            guard await connectWithin(timeout, connection) else { return .unreachable }
            opened = true
        }
        defer { if opened { connection.disconnect() } }
        do {
            guard case .ok = try await connection.request(.open(chatID: chatID)) else { return .alreadyAnswered }
            let reply = try await connection.request(actionID == allow ? .approve(blockID: blockID, always: false)
                                                                       : .deny(blockID: blockID))
            switch reply {
            case .line(let text) where text == alreadyAnsweredLine: return .alreadyAnswered
            case .refused: return .alreadyAnswered
            default: return .answered
            }
        } catch {
            return .unreachable
        }
    }

    @MainActor
    private static func connectWithin(_ timeout: Duration, _ connection: MacConnection) async -> Bool {
        let connecting = Task { await connection.connect() }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            connecting.cancel()
        }
        await connecting.value
        timer.cancel()
        if case .connected = connection.state { return true }
        connection.disconnect()
        return false
    }
}
