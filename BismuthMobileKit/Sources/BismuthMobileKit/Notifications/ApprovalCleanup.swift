import BismuthWire
import Foundation

/// Which delivered approval notifications are out of date.
public enum ApprovalCleanup {
    /// The identifiers of delivered `APPROVAL` notifications whose chat is no longer awaiting approval (or is gone).
    public static func staleIdentifiers(delivered: [(identifier: String, category: String, userInfo: [AnyHashable: Any])],
                                        chats: [RemoteChat]) -> [String] {
        let waiting = Set(chats.filter { $0.state == .awaitingApproval }.map(\.id))
        return delivered.compactMap { item in
            guard item.category == NotificationActions.category else { return nil }
            if let text = item.userInfo[NotificationActions.chatIDKey] as? String, let id = UUID(uuidString: text),
               waiting.contains(id) { return nil }
            return item.identifier
        }
    }
}
