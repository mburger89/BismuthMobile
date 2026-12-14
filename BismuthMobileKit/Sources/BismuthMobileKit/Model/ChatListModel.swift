import BismuthWire
import Foundation
import Observation

/// The chat list: live from the Mac, or the cached copy while the Mac is out of reach.
@MainActor @Observable
public final class ChatListModel {
    public var chats: [RemoteChat] = []
    /// True while `chats` is the cached copy.
    public private(set) var isOffline = false
    /// The last thing that went wrong, for the screen to show.
    public private(set) var lastError: String?

    @ObservationIgnored private let connection: MacConnection
    @ObservationIgnored private let cache: OfflineCache?

    public init(connection: MacConnection, cache: OfflineCache? = nil) {
        self.connection = connection
        self.cache = cache
        chats = cache?.chats() ?? []
        isOffline = true
    }

    public func refresh() async {
        if connection.state == .notPaired {
            cache?.clear()
            chats = []
            return
        }
        do {
            guard case .chats(let list) = try await connection.request(.chats) else { return }
            chats = list
            isOffline = false
            lastError = nil
            cache?.save(chats: list)
        } catch {
            chats = cache?.chats() ?? chats
            isOffline = true
        }
    }

    public func delete(_ id: UUID) async {
        await perform(.delete(chatID: id))
        if lastError == nil { cache?.remove(chatID: id) }
    }

    public func stop(_ id: UUID) async {
        await perform(.stopChat(chatID: id))
    }

    private func perform(_ request: RemoteRequest) async {
        lastError = nil
        do {
            if case .refused(let text) = try await connection.request(request) { lastError = text; return }
        } catch {
            lastError = error.localizedDescription
            return
        }
        await refresh()
    }
}
