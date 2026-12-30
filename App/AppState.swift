import BismuthMobileKit
import Foundation
import Observation
import SwiftUI
import UserNotifications

enum Route: Hashable {
    /// A chat, or a new one for nil.
    case chat(UUID?)
}

/// Launch arguments for the simulator pass: `-preview-mac` runs on an in-memory Mac; the others only exist in debug builds.
struct LaunchOptions {
    var previewMac = false
    var unpaired = false
    var screen: String?

    init(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        previewMac = arguments.contains("-preview-mac")
        #if DEBUG
        unpaired = arguments.contains("-preview-unpaired")
        if let index = arguments.firstIndex(of: "-preview-screen"), index + 1 < arguments.count { screen = arguments[index + 1] }
        #endif
    }
}

/// Everything the screens share: one connection, one chat model, the chat list and the offline cache.
@MainActor @Observable
final class AppState {
    static let shared = AppState()

    let launch = LaunchOptions()
    let connection: MacConnection
    let chat: ChatModel
    let list: ChatListModel
    let cache: OfflineCache
    let credentials: any CredentialStore
    /// Lives here, not in the pairing screen, so that a failure is still there after the connection has tried.
    let pairing: PairingModel

    /// The open chat as a path of at most one route; notification taps, `chatSwitched` and debug screens set it.
    var path: [Route] = []
    /// The same thing as a selection, for the split view: the chat list highlights it and the detail column shows it.
    var selection: Route? {
        get { path.last }
        set { path = newValue.map { [$0] } ?? [] }
    }
    var showSettings = false
    var showTaskCard = false
    var showModels = false
    var isActive = true
    /// Why registering for remote notifications failed, for Settings.
    var pushRegistrationError: String?
    /// Set by a notification tap: the chat to open once the app is up.

    @ObservationIgnored private(set) var pushToken: String?
    @ObservationIgnored private var started = false

    static let bundleID = Bundle.main.bundleIdentifier ?? "dev.bismuth.BismuthMobile"
    static var pushEnvironment: PushEnvironment {
        #if DEBUG
        .development
        #else
        .production
        #endif
    }


    private init() {
        let options = LaunchOptions()
        let directory: URL
        if options.previewMac {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("bismuth-preview-cache")
            try? FileManager.default.removeItem(at: directory)
            credentials = MemoryCredentialStore(options.unpaired ? nil : PreviewMac.credentials)
            connection = MacConnection(credentials: credentials, transport: { PreviewMac() })
        } else {
            let support = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
            directory = support.appendingPathComponent("Cache")
            credentials = KeychainCredentialStore()
            connection = MacConnection(credentials: credentials)
        }
        cache = OfflineCache(directory: directory)
        chat = ChatModel(connection: connection, cache: cache)
        list = ChatListModel(connection: connection, cache: cache)
        pairing = PairingModel(connection: connection, deviceName: UIDevice.current.name, topic: Self.bundleID)
        let list = list
        chat.onChatListChanged = { Task { await list.refresh() } }
        chat.onChatSwitched = { [weak self] id in self?.path = [.chat(id)] }
        watchPairing()
    }

    /// Drafts belong to the paired Mac's chats: they go with it, whether this phone unpaired or the Mac dropped it.
    /// Another Mac can only be paired after that.
    private func watchPairing() {
        withObservationTracking { _ = connection.state } onChange: { [weak self] in
            // The change is told before it is made, so look a turn later.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.connection.state == .notPaired { ComposerDraft.forgetAll() }
                self.watchPairing()
            }
        }
    }

    // MARK: Launch

    func start() async {
        guard !started else { return }
        started = true
        await connection.connect()
        #if DEBUG
        if launch.screen != nil { await showDebugScreen() }
        #endif
    }

    // MARK: Connecting

    /// Runs each time the connection comes up (also after pairing).
    func didConnect() async {
        // A chat opened before this connection (cold launch, or while offline) shows its cached copy: bring it to life now.
        await chat.reattachIfNeeded()
        await list.refresh()
        if !launch.previewMac { await requestNotificationPermission() }
        await registerPush()
        await sendForeground()
        await removeStaleApprovals()
    }

    func setActive(_ active: Bool) async {
        isActive = active
        await sendForeground()
    }

    private func sendForeground() async {
        guard case .connected = connection.state else { return }
        _ = try? await connection.request(.foreground(isActive))
    }

    // MARK: Push

    func receivedPushToken(_ token: String) async {
        pushToken = token
        await registerPush()
    }

    private func registerPush() async {
        guard let pushToken, case .connected = connection.state else { return }
        _ = try? await connection.request(.registerPush(token: pushToken, environment: Self.pushEnvironment, topic: Self.bundleID))
    }

    private func requestNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    /// Removes delivered approval notifications that were answered elsewhere.
    private func removeStaleApprovals() async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().map { note in
            (identifier: note.request.identifier, category: note.request.content.categoryIdentifier,
             userInfo: note.request.content.userInfo)
        }
        let stale = ApprovalCleanup.staleIdentifiers(delivered: delivered, chats: list.chats)
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }
    }

    // MARK: Opening chats

    func openChat(_ id: UUID) {
        // The chat goes live by itself once the connection is up (`didConnect`), so a cold launch needs no waiting here.
        path = [.chat(id)]
    }

    func unpair() async throws {
        try await connection.unpair(clearing: cache)
        list.chats = []
        chat.blocks = []
        path = []
        showSettings = false
    }

    // MARK: Debug screens

    #if DEBUG
    private func showDebugScreen() async {
        switch launch.screen {
        case "list": break
        case "chat-code": path = [.chat(PreviewMac.codeID)]
        case "chat-approval": path = [.chat(PreviewMac.approvalID)]
        case "chat-running", "slash", "edit": path = [.chat(PreviewMac.runningID)]
        case "task", "task-edit": path = [.chat(PreviewMac.runningID)]; showTaskCard = true
        case "models", "confirm": path = [.chat(PreviewMac.runningID)]; showModels = true
        case "settings": showSettings = true
        case "offline", "offline-chat":
            await list.refresh()
            await chat.open(PreviewMac.codeID)
            connection.disconnect()
            await list.refresh()
            if launch.screen == "offline-chat" { path = [.chat(PreviewMac.codeID)] }
        default: break
        }
    }
    #endif
}
