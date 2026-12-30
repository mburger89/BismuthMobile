import Foundation

/// A photo in the message box. It has an identity of its own, so that no view looks it up by its place.
public struct DraftPhoto: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let data: Data

    public init(_ data: Data) { self.data = data }
}

public extension [DraftPhoto] {
    /// What is sent.
    var data: [Data] { map(\.data) }

    mutating func remove(_ id: DraftPhoto.ID) {
        removeAll { $0.id == id }
    }
}
