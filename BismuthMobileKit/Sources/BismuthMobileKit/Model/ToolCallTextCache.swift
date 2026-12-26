import BismuthWire

/// The texts of the calls on screen, so that a streamed word or a new height does not build them again.
@MainActor
public final class ToolCallTextCache {
    private struct Entry {
        let record: ToolBlockRecord
        let text: ToolCallText
        var pieces: [ToolCallText.Piece]?
    }

    private var entries: [String: Entry] = [:]
    private(set) var builds = 0
    private(set) var pieceBuilds = 0

    public init() {}

    public func text(_ id: String, _ record: ToolBlockRecord) -> ToolCallText { entry(id, record).text }

    /// All of the arguments. Only asked for while the call waits, or once the reader opens it.
    public func pieces(_ id: String, _ record: ToolBlockRecord) -> [ToolCallText.Piece] {
        var entry = entry(id, record)
        if let pieces = entry.pieces { return pieces }
        pieceBuilds += 1
        let pieces = entry.text.pieces()
        entry.pieces = pieces
        entries[id] = entry
        return pieces
    }

    /// Drops the calls whose block is not among `ids`.
    public func keep(_ ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }

    public func clear() { entries = [:] }

    private func entry(_ id: String, _ record: ToolBlockRecord) -> Entry {
        if let entry = entries[id], entry.record == record { return entry }
        builds += 1
        let entry = Entry(record: record, text: ToolCallText(record))
        entries[id] = entry
        return entry
    }
}
