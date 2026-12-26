/// When the buttons of a waiting call take a press. The next call's buttons land where the last ones were, so allowing
/// waits until they have stood still for a moment, as on the Mac; denying does not. One answer goes out at a time.
public struct ApprovalGate: Sendable {
    /// The Mac's time.
    public static let settleTime = Duration.milliseconds(500)

    private var stoodSince: ContinuousClock.Instant?
    /// An answer is on its way to the Mac.
    public private(set) var isSent = false

    public init() {}

    public var canDeny: Bool { !isSent }

    /// The buttons appeared, or are somewhere else than before.
    public mutating func moved(at now: ContinuousClock.Instant) { stoodSince = now }

    /// How long until the buttons have stood still long enough.
    public func wait(at now: ContinuousClock.Instant) -> Duration {
        guard let stoodSince else { return Self.settleTime }
        return max(.zero, Self.settleTime - stoodSince.duration(to: now))
    }

    public func canAllow(at now: ContinuousClock.Instant) -> Bool { !isSent && wait(at: now) == .zero }

    /// Takes a press: false when it is dropped. VoiceOver and keyboard presses come this way too.
    public mutating func send(allows: Bool, at now: ContinuousClock.Instant) -> Bool {
        guard allows ? canAllow(at: now) : canDeny else { return false }
        isSent = true
        return true
    }

    /// The Mac has answered, or the answer could not be sent.
    public mutating func answered() { isSent = false }
}
