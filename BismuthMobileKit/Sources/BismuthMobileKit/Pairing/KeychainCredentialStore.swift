import BismuthWire
import Foundation
import Security

/// Keeps the pairing in the Keychain. Readable after the first unlock since the notification action handler must reach
/// it while the phone is locked; never leaves this device.
public struct KeychainCredentialStore: CredentialStore {
    private let service: String
    private let account = "paired-mac"

    public init(service: String = "dev.bismuth.BismuthMobile.pairing") { self.service = service }

    public struct KeychainError: Error, Equatable { public let status: OSStatus }

    private var identity: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    public func load() -> PhoneCredentials? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? RemoteProtocol.makeDecoder().decode(PhoneCredentials.self, from: data)
    }

    public func save(_ credentials: PhoneCredentials) throws {
        let data = try RemoteProtocol.makeEncoder().encode(credentials)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(identity as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        var add = identity
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }

    public func clear() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
