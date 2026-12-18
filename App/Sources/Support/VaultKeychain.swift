import CryptoKit
import Foundation
import LocalAuthentication
import NoteLumeCore
import Security

/// Optional Touch ID / login-password shortcut for unlocking. The vault key is kept in this Mac's Keychain
/// (this device only, never synced) and is handed back only after the system authentication prompt succeeds.
/// The passphrase and recovery code remain the real way in on any other Mac.
enum VaultKeychain {
    private static let service = "com.cybasoft.notelume.vault"

    /// Identifies a vault by its salt, so a changed or different vault never reuses a stale key.
    static func account(for file: VaultFile) -> String { file.salt }

    static var isAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    static func hasKey(for file: VaultFile) -> Bool {
        var query = baseQuery(account(for: file))
        query[kSecReturnAttributes as String] = true
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func store(_ key: SymmetricKey, for file: VaultFile) {
        remove(for: file)
        var query = baseQuery(account(for: file))
        query[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(query as CFDictionary, nil)
    }

    static func remove(for file: VaultFile) {
        SecItemDelete(baseQuery(account(for: file)) as CFDictionary)
    }

    /// Asks the system to authenticate, then returns the stored key.
    static func load(for file: VaultFile, reason: String) async -> SymmetricKey? {
        let context = LAContext()
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
        guard ok else { return nil }
        var query = baseQuery(account(for: file))
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return SymmetricKey(data: data)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
