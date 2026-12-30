import BismuthMobileKit
import Foundation
import Observation

/// What stands in the message box and is not sent yet, one draft per chat.
@MainActor @Observable
final class ComposerDraft {
    var text = "" { didSet { keep() } }
    var photos: [DraftPhoto] = [] { didSet { keep() } }
    @ObservationIgnored private var chatID: UUID?
    /// The round in which the shown draft was put in the box; an earlier one is forgotten and writes nothing.
    @ObservationIgnored private var round = 0
    /// Shared, so that a draft is still there after Back on iPhone, which throws the chat's view away. Memory only.
    private static var kept: [UUID: Content] = [:]
    /// Goes up each time all drafts are forgotten.
    private static var current = 0

    /// Where something that takes a while belongs: a chat, as long as its drafts are not forgotten.
    struct Place {
        fileprivate let chatID: UUID?
        fileprivate let round: Int
    }

    /// The chat in the box now.
    var place: Place { Place(chatID: chatID, round: round) }

    /// Drops every draft, the one in the box included: they are the chats of a Mac this phone no longer has.
    static func forgetAll() {
        current += 1
        kept = [:]
    }

    private struct Content {
        var text = ""
        var photos: [DraftPhoto] = []
        var isEmpty: Bool { text.isEmpty && photos.isEmpty }
    }

    /// Puts that chat's draft in the box.
    func show(_ id: UUID?) {
        guard id != chatID || round != Self.current else { return }
        let content = id.flatMap { Self.kept[$0] } ?? Content()
        chatID = nil
        text = content.text
        photos = content.photos
        chatID = id
        round = Self.current
    }

    /// Empties the draft of the chat a message was sent from.
    func sent(from origin: Place) {
        change(origin) { $0 = Content() }
    }

    /// A photo goes to the chat it was picked or taken in.
    func add(_ photo: Data, to origin: Place) {
        change(origin) { $0.photos.append(DraftPhoto(photo)) }
    }

    /// Takes a queued message back into the box: its text after what is already typed, and its photos.
    func pullBack(_ id: String, from chat: ChatModel) async {
        let origin = place
        guard let pulled = await chat.pullBack(id, currentPhotos: photos.count) else { return }
        change(origin) { content in
            content.text = content.text.isEmpty ? pulled.text : content.text + "\n" + pulled.text
            content.photos += pulled.photos.map(DraftPhoto.init)
        }
    }

    /// Changes one chat's draft, which need not be the one in the box by now.
    private func change(_ origin: Place, _ change: (inout Content) -> Void) {
        guard origin.round == Self.current else { return }
        if origin.chatID == chatID {
            var content = Content(text: text, photos: photos)
            change(&content)
            text = content.text
            photos = content.photos
        } else if let id = origin.chatID {
            var content = Self.kept[id] ?? Content()
            change(&content)
            Self.store(content, for: id)
        }
    }

    private func keep() {
        if let chatID, round == Self.current { Self.store(Content(text: text, photos: photos), for: chatID) }
    }

    /// An empty draft leaves no entry.
    private static func store(_ content: Content, for id: UUID) {
        kept[id] = content.isEmpty ? nil : content
    }
}
