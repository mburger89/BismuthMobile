/// Whether the chat goes to its end by itself after a change.
public enum TranscriptFollow {
    /// `waiting` and `before` are the ids of the calls that wait for an answer, after the change and before it.
    /// While one waits, the chat goes to the end once, when the call appears, and then leaves the reader in place.
    public static func toBottom(grew: Bool, waiting: [String], before: [String]) -> Bool {
        if waiting.isEmpty { return grew }
        return waiting.contains { !before.contains($0) }
    }
}
