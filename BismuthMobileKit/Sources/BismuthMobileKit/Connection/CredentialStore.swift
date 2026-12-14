import BismuthWire
import Foundation

public struct PhoneCredentials: Codable, Sendable, Equatable {
    public var deviceID: UUID
    public var key: String
    public var macName: String
    public var invite: PairingInvite

    public init(deviceID: UUID, key: String, macName: String, invite: PairingInvite) {
        self.deviceID = deviceID
        self.key = key
        self.macName = macName
        self.invite = invite
    }
}

public protocol CredentialStore: Sendable {
    func load() -> PhoneCredentials?
    func save(_ credentials: PhoneCredentials) throws
    func clear() throws
}

/// Keeps credentials in memory only; for tests and previews.
public final class MemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: PhoneCredentials?

    public init(_ credentials: PhoneCredentials? = nil) { stored = credentials }

    public func load() -> PhoneCredentials? { lock.withLock { stored } }
    public func save(_ credentials: PhoneCredentials) throws { lock.withLock { stored = credentials } }
    public func clear() throws { lock.withLock { stored = nil } }
}
