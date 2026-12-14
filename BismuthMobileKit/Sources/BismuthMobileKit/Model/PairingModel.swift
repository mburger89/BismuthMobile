import BismuthWire
import Foundation
import Observation

/// Pairing from a scanned code or a pasted link.
@MainActor @Observable
public final class PairingModel {
    public private(set) var isPairing = false
    public private(set) var error: String?
    static let notAPairingLink = "That isn't a Bismuth pairing code."

    @ObservationIgnored private let connection: MacConnection
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let topic: String

    public init(connection: MacConnection, deviceName: String, topic: String) {
        self.connection = connection
        self.deviceName = deviceName
        self.topic = topic
    }

    /// Pairs with the Mac the link describes. Returns true when paired.
    @discardableResult
    public func pair(link: String) async -> Bool {
        guard !isPairing else { return false }
        guard let invite = PairingInvite(link: link.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = Self.notAPairingLink
            return false
        }
        isPairing = true
        error = nil
        defer { isPairing = false }
        do {
            try await connection.pair(with: invite, device: PhoneDeviceInfo(name: deviceName, topic: topic))
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
