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

/// The Allow and Deny buttons on an approval notification. The push payload carries `chat` and `block`.
public enum NotificationActions {
    public static let category = "APPROVAL"
    public static let allow = "ALLOW"
    public static let deny = "DENY"
    public static let chatIDKey = "chat"
    public static let blockIDKey = "block"
    static let alreadyAnsweredLine = "Already answered."

    /// Answers an approval on a connection of its own, so the app's live connection (and the chat it shows) is never
    /// touched. Connects (waiting at most `timeout`), opens the chat for that connection, sends the answer and closes.
    /// A payload or action this build cannot read, a phone that is no longer paired, and an approval the Mac no longer
    /// knows all count as `.alreadyAnswered`: the notification is cleared rather than left to be tapped again.
    @MainActor
    public static func handle(actionID: String, userInfo: [AnyHashable: Any], credentials: any CredentialStore,
                              timeout: Duration = .seconds(10),
                              transport: @escaping () -> any LineTransport = { NWLineTransport() },
                              clock: any Clock<Duration> = ContinuousClock()) async -> ActionResult {
        guard actionID == allow || actionID == deny,
              let chatText = userInfo[chatIDKey] as? String, let chatID = UUID(uuidString: chatText),
              let blockID = userInfo[blockIDKey] as? String,
              credentials.load() != nil else { return .alreadyAnswered }
        let connection = MacConnection(credentials: credentials, transport: transport, clock: clock)
        defer { connection.disconnect() }
        guard await connectWithin(timeout, connection) else {
            return connection.state == .notPaired ? .alreadyAnswered : .unreachable
        }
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
        return false
    }
}
