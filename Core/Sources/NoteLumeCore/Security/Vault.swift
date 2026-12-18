import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: Error, LocalizedError, Sendable, Equatable {
    case wrongPassphrase
    case invalidRecoveryCode
    case malformedVaultFile
    case unsupportedVersion(Int)
    case malformedCiphertext
    case decryptionFailed
    case locked
    case alreadyExists

    public var errorDescription: String? {
        switch self {
        case .wrongPassphrase: return "That passphrase is not correct."
        case .invalidRecoveryCode: return "That recovery code is not correct."
        case .malformedVaultFile: return "The vault file is damaged and could not be read."
        case .unsupportedVersion(let v): return "The vault file uses version \(v), which this version of NoteLume does not understand."
        case .malformedCiphertext: return "This locked note is not in a format NoteLume can read."
        case .decryptionFailed: return "This locked note could not be decrypted with the current vault key."
        case .locked: return "Unlock your notes first."
        case .alreadyExists: return "A vault already exists for this notes folder."
        }
    }
}

/// The on-disk description of the vault (`.notelume-vault` in the notes folder, so it syncs with the notes).
/// It holds no secret by itself: the vault key is wrapped by a key derived from the passphrase, and again by
/// the recovery code. Losing both the passphrase and the recovery code makes locked notes unreadable.
public struct VaultFile: Codable, Equatable, Sendable {
    public static let fileName = ".notelume-vault"
    public static let currentVersion = 1

    public var version: Int
    public var kdf: String
    public var iterations: Int
    /// Base64 salt for the passphrase key derivation.
    public var salt: String
    /// Base64 AES-GCM box of the vault key under the passphrase-derived key.
    public var wrappedKey: String
    /// Base64 AES-GCM box of the vault key under the recovery-code-derived key.
    public var recoveryWrappedKey: String

    public static func url(in directory: URL) -> URL { directory.appendingPathComponent(fileName) }

    public static func load(from directory: URL) throws -> VaultFile? {
        let url = Self.url(in: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(VaultFile.self, from: data) else {
            throw VaultError.malformedVaultFile
        }
        guard file.version <= VaultFile.currentVersion else { throw VaultError.unsupportedVersion(file.version) }
        return file
    }

    public func save(to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url(in: directory), options: .atomic)
    }
}

/// Creates and opens the vault, and seals and opens note bodies.
public enum Vault {
    public static let defaultIterations = 600_000
    public static let armorHeader = "notelume-enc:v1"

    public struct Created: Sendable {
        public var file: VaultFile
        public var key: SymmetricKey
        /// Shown to the user once. Needed to recover if the passphrase is forgotten.
        public var recoveryCode: String
    }

    // MARK: Vault lifecycle

    public static func create(passphrase: String, iterations: Int = defaultIterations) throws -> Created {
        let vaultKey = SymmetricKey(size: .bits256)
        let salt = randomBytes(16)
        let kek = deriveKey(passphrase: passphrase, salt: salt, iterations: iterations)
        let recovery = randomBytes(20)

        let file = VaultFile(
            version: VaultFile.currentVersion, kdf: "pbkdf2-sha256", iterations: iterations,
            salt: salt.base64EncodedString(),
            wrappedKey: try wrap(vaultKey, with: kek).base64EncodedString(),
            recoveryWrappedKey: try wrap(vaultKey, with: recoveryKey(recovery)).base64EncodedString())
        return Created(file: file, key: vaultKey, recoveryCode: formatRecoveryCode(recovery))
    }

    public static func unlock(_ file: VaultFile, passphrase: String) throws -> SymmetricKey {
        guard let salt = Data(base64Encoded: file.salt), let boxed = Data(base64Encoded: file.wrappedKey) else {
            throw VaultError.malformedVaultFile
        }
        let kek = deriveKey(passphrase: passphrase, salt: salt, iterations: file.iterations)
        do { return try unwrap(boxed, with: kek) } catch { throw VaultError.wrongPassphrase }
    }

    public static func unlock(_ file: VaultFile, recoveryCode: String) throws -> SymmetricKey {
        guard let bytes = parseRecoveryCode(recoveryCode), let boxed = Data(base64Encoded: file.recoveryWrappedKey) else {
            throw VaultError.invalidRecoveryCode
        }
        do { return try unwrap(boxed, with: recoveryKey(bytes)) } catch { throw VaultError.invalidRecoveryCode }
    }

    /// A copy of `file` whose passphrase is `newPassphrase`. The vault key, and so every locked note, is unchanged.
    public static func changingPassphrase(of file: VaultFile, key: SymmetricKey, to newPassphrase: String,
                                          iterations: Int = defaultIterations) throws -> VaultFile {
        let salt = randomBytes(16)
        var updated = file
        updated.iterations = iterations
        updated.salt = salt.base64EncodedString()
        updated.wrappedKey = try wrap(key, with: deriveKey(passphrase: newPassphrase, salt: salt, iterations: iterations)).base64EncodedString()
        return updated
    }

    // MARK: Sealing note bodies

    /// Encrypts `plaintext` for the note. Deterministic: the same key, note and text always give the same
    /// output (the nonce is derived from them), so unchanged notes serialize identically and compare equal.
    /// The note ID is not bound into the ciphertext, so a conflict copy or imported note stays readable.
    public static func seal(_ plaintext: String, key: SymmetricKey, noteID: UUID) -> String {
        let data = Data(plaintext.utf8)
        var nonceInput = Data(noteID.uuidString.lowercased().utf8)
        nonceInput.append(data)
        let nonceBytes = Data(HMAC<SHA256>.authenticationCode(for: nonceInput, using: subkey(key, "notelume/body/nonce")).prefix(12))
        // Fixed-size inputs make these calls infallible.
        let box = try! AES.GCM.seal(data, using: subkey(key, "notelume/body/enc"), nonce: AES.GCM.Nonce(data: nonceBytes))
        return armor(box.combined!)
    }

    public static func open(_ armored: String, key: SymmetricKey) throws -> String {
        guard let combined = dearmor(armored) else { throw VaultError.malformedCiphertext }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let data = try AES.GCM.open(box, using: subkey(key, "notelume/body/enc"))
            guard let text = String(data: data, encoding: .utf8) else { throw VaultError.malformedCiphertext }
            return text
        } catch let error as VaultError {
            throw error
        } catch {
            throw VaultError.decryptionFailed
        }
    }

    static func armor(_ combined: Data) -> String {
        let b64 = combined.base64EncodedString()
        var lines = [armorHeader]
        var index = b64.startIndex
        while index < b64.endIndex {
            let end = b64.index(index, offsetBy: 76, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append(String(b64[index..<end]))
            index = end
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func dearmor(_ text: String) -> Data? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(armorHeader) else { return nil }
        let payload = trimmed.dropFirst(armorHeader.count).filter { !$0.isWhitespace }
        return Data(base64Encoded: String(payload))
    }

    // MARK: Primitives

    private static func subkey(_ key: SymmetricKey, _ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, salt: Data(), info: Data(info.utf8), outputByteCount: 32)
    }

    private static func wrap(_ key: SymmetricKey, with kek: SymmetricKey) throws -> Data {
        let raw = key.withUnsafeBytes { Data($0) }
        return try AES.GCM.seal(raw, using: kek).combined!
    }

    private static func unwrap(_ boxed: Data, with kek: SymmetricKey) throws -> SymmetricKey {
        let raw = try AES.GCM.open(try AES.GCM.SealedBox(combined: boxed), using: kek)
        guard raw.count == 32 else { throw VaultError.malformedVaultFile }
        return SymmetricKey(data: raw)
    }

    private static func recoveryKey(_ bytes: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes), salt: Data(),
                               info: Data("notelume/recovery".utf8), outputByteCount: 32)
    }

    static func deriveKey(passphrase: String, salt: Data, iterations: Int) -> SymmetricKey {
        let password = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status = password.withUnsafeBufferPointer { pw in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    UnsafeRawPointer(pw.baseAddress!).assumingMemoryBound(to: Int8.self), password.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                    &derived, derived.count)
            }
        }
        precondition(status == kCCSuccess, "PBKDF2 failed")
        return SymmetricKey(data: derived)
    }

    private static func randomBytes(_ count: Int) -> Data {
        SymmetricKey(size: SymmetricKeySize(bitCount: count * 8)).withUnsafeBytes { Data($0) }
    }

    // MARK: Recovery code

    /// `ABCD-EF01-…`: hexadecimal in groups of four.
    static func formatRecoveryCode(_ bytes: Data) -> String {
        let hex = bytes.map { String(format: "%02X", $0) }.joined()
        var groups: [String] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let end = hex.index(index, offsetBy: 4, limitedBy: hex.endIndex) ?? hex.endIndex
            groups.append(String(hex[index..<end]))
            index = end
        }
        return groups.joined(separator: "-")
    }

    static func parseRecoveryCode(_ code: String) -> Data? {
        let hex = code.filter { $0.isHexDigit }
        guard hex.count == 40 else { return nil }
        var bytes = Data()
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}

/// Holds the unlocked vault key in memory only. Shared between the app model, the store and open editors.
public final class VaultKeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var key: SymmetricKey?

    public init() {}

    public var current: SymmetricKey? {
        lock.lock(); defer { lock.unlock() }
        return key
    }

    public var isUnlocked: Bool { current != nil }

    public func set(_ newKey: SymmetricKey) {
        lock.lock(); defer { lock.unlock() }
        key = newKey
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        key = nil
    }
}
