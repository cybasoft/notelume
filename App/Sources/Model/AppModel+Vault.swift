import AppKit
import CryptoKit
import NoteLumeCore
import SwiftUI

/// What the user wanted when a prompt interrupted them, so it can finish once the vault is open.
enum VaultFollowUp: Equatable {
    case none
    case lock(UUID)
    case open(UUID)
    case lockMany([UUID])
    case removeLocks([UUID])
}

extension AppModel {
    var hasVault: Bool { vaultFile != nil }

    func reloadVaultState() {
        vaultFile = try? store?.vaultFile()
        isVaultUnlocked = store?.vaultKey.isUnlocked ?? false
    }

    var biometricsAvailable: Bool {
        guard let file = vaultFile, settings?.vaultBiometricsEnabled == true else { return false }
        return VaultKeychain.isAvailable && VaultKeychain.hasKey(for: file)
    }

    // MARK: Creating and opening the vault

    /// Creates the vault for this notes folder and opens it. Returns the recovery code to show the user.
    func createVault(passphrase: String) async throws -> String {
        guard let store else { throw NoteError.directoryUnavailable(URL(fileURLWithPath: "/")) }
        if try store.vaultFile() != nil { throw VaultError.alreadyExists }
        let created = try await Task.detached(priority: .userInitiated) { try Vault.create(passphrase: passphrase) }.value
        try created.file.save(to: store.notesDirectory)
        vaultFile = created.file
        didOpenVault(with: created.key)
        return created.recoveryCode
    }

    func unlockVault(passphrase: String) async throws {
        guard let store, let file = try vaultFile ?? store.vaultFile() else { throw VaultError.malformedVaultFile }
        let key = try await Task.detached(priority: .userInitiated) { try Vault.unlock(file, passphrase: passphrase) }.value
        vaultFile = file
        didOpenVault(with: key)
    }

    func unlockVault(recoveryCode: String) async throws {
        guard let store, let file = try vaultFile ?? store.vaultFile() else { throw VaultError.malformedVaultFile }
        let key = try await Task.detached(priority: .userInitiated) { try Vault.unlock(file, recoveryCode: recoveryCode) }.value
        vaultFile = file
        didOpenVault(with: key)
    }

    /// Touch ID / login password. Returns false if the user cancelled or no key is stored.
    @discardableResult
    func unlockVaultWithBiometrics() async -> Bool {
        guard let file = vaultFile, settings?.vaultBiometricsEnabled == true else { return false }
        guard let key = await VaultKeychain.load(for: file, reason: "Unlock your locked notes") else { return false }
        // The Keychain key must still match this vault; a wrong key never opens a note.
        guard didOpenVault(with: key, verifying: file) else { return false }
        return true
    }

    func setBiometricUnlock(_ enabled: Bool) {
        guard let settings, let file = vaultFile else { return }
        if enabled {
            guard let key = store?.vaultKey.current else { lastError = "Unlock your notes first, then turn on Touch ID."; return }
            VaultKeychain.store(key, for: file)
            settings.vaultBiometricsEnabled = true
        } else {
            VaultKeychain.remove(for: file)
            settings.vaultBiometricsEnabled = false
        }
    }

    func changeVaultPassphrase(to newPassphrase: String) async throws {
        guard let store, let file = vaultFile, let key = store.vaultKey.current else { throw VaultError.locked }
        let updated = try await Task.detached(priority: .userInitiated) {
            try Vault.changingPassphrase(of: file, key: key, to: newPassphrase)
        }.value
        try updated.save(to: store.notesDirectory)
        // The salt identifies the Keychain item, so move it.
        if settings?.vaultBiometricsEnabled == true {
            VaultKeychain.remove(for: file)
            VaultKeychain.store(key, for: updated)
        }
        vaultFile = updated
    }

    @discardableResult
    private func didOpenVault(with key: SymmetricKey, verifying file: VaultFile? = nil) -> Bool {
        guard let store else { return false }
        // A key that cannot open any locked note is stale; ignore it.
        if file != nil, keyFailsOnALockedNote(key) { return false }
        store.vaultKey.set(key)
        isVaultUnlocked = true
        for session in sessions.values where session.document.isLocked { session.unlockIfPossible() }
        scheduleVaultAutoLock()
        return true
    }

    /// True when there is a locked note and `key` does not open it.
    private func keyFailsOnALockedNote(_ key: SymmetricKey) -> Bool {
        guard let store, let id = try? store.lockedNoteIDs().first,
              let text = try? String(contentsOf: store.notesDirectory.appendingPathComponent(NoteFileName.filename(for: id)), encoding: .utf8)
        else { return false }
        var doc = NoteDocument(text: text, filenameID: id)
        return !doc.unlock(with: key)
    }

    // MARK: Locking again

    /// Saves, then forgets the key and every locked note's text. Open windows show the unlock prompt.
    func lockVault() async {
        guard let store, store.vaultKey.isUnlocked else { return }
        await flushAll()
        for session in sessions.values where session.document.isLocked { session.relock() }
        store.vaultKey.clear()
        isVaultUnlocked = false
        vaultLocksAt = nil
        vaultTimer?.cancel()
        vaultTimer = nil
    }

    /// Postpones the automatic lock; called when a locked note is opened or edited.
    func noteVaultActivity() {
        guard isVaultUnlocked else { return }
        scheduleVaultAutoLock()
    }

    func scheduleVaultAutoLock() {
        let minutes = settings?.vaultAutoLockMinutes ?? 15
        vaultLocksAt = minutes > 0 ? Date().addingTimeInterval(Double(minutes) * 60) : nil
        vaultTimer?.cancel()
        guard minutes > 0 else { vaultTimer = nil; return }
        vaultTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled, let due = self.vaultLocksAt else { return }
                // Typing in a locked note counts as activity, so it never locks mid-sentence.
                if self.sessions.values.contains(where: { $0.document.isLocked && $0.hasUnsavedChanges }) {
                    self.vaultLocksAt = Date().addingTimeInterval(Double(minutes) * 60)
                } else if Date() >= due {
                    await self.lockVault()
                    return
                }
            }
        }
    }

    // MARK: Locking and unlocking a note

    /// Entry point for "Lock Note": asks for what is missing (a vault, the passphrase), then confirms.
    func requestLock(_ id: UUID) {
        guard summary(id)?.isLocked != true else { return }
        if !hasVault { vaultPrompts?.show(.setup, followUp: .lock(id)); return }
        if !isVaultUnlocked { vaultPrompts?.show(.unlock, followUp: .lock(id)); return }
        confirmAndLock(id)
    }

    private func confirmAndLock(_ id: UUID) {
        let alert = NSAlert()
        alert.messageText = "Lock this note?"
        alert.informativeText = "Its text will be encrypted in the notes folder and kept out of search, previews, Spotlight and reminders. The title, tags and any pasted images stay readable. You'll need your passphrase to open it again."
        alert.addButton(withTitle: "Lock Note")
        alert.addButton(withTitle: "Cancel")
        let box = NSButton(checkboxWithTitle: "Delete this note's earlier saved versions (they contain the readable text)", target: nil, action: nil)
        box.state = .on
        alert.accessoryView = box
        alert.accessoryView?.frame.size = box.fittingSize
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let purge = box.state == .on
        Task { await performLock(id, purgingHistory: purge) }
    }

    func performLock(_ id: UUID, purgingHistory: Bool) async {
        guard let store else { return }
        do {
            await sessions[id]?.flush()
            try await store.lockNote(id, purgingHistory: purgingHistory)
            await sessions[id]?.diskDidChange()
            refresh()
        } catch { lastError = error.localizedDescription }
    }

    func requestRemoveLock(_ id: UUID) {
        guard summary(id)?.isLocked == true else { return }
        if !isVaultUnlocked { vaultPrompts?.show(.unlock, followUp: .none); return }
        let alert = NSAlert()
        alert.messageText = "Remove the lock from this note?"
        alert.informativeText = "The note will be saved as readable text again and will appear in search, previews and Spotlight."
        alert.addButton(withTitle: "Remove Lock")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do {
                await sessions[id]?.flush()
                try await store?.unlockNotePermanently(id)
                await sessions[id]?.diskDidChange()
                refresh()
            } catch { lastError = error.localizedDescription }
        }
    }

    func finish(_ followUp: VaultFollowUp) {
        switch followUp {
        case .none: break
        case .lock(let id): if isVaultUnlocked { confirmAndLock(id) }
        case .open(let id): openNote(id)
        case .lockMany(let ids): if isVaultUnlocked { requestLock(ids) }
        case .removeLocks(let ids): if isVaultUnlocked { requestRemoveLock(ids) }
        }
    }
}
