import AppKit
import NoteLumeCore

/// Notes picked for a bulk action. Separate from the note open in the editor.
struct NoteSelection: Equatable {
    private(set) var ids: Set<UUID> = []
    /// Where a ⇧-click range starts.
    private var anchor: UUID?

    var isEmpty: Bool { ids.isEmpty }
    var count: Int { ids.count }
    func contains(_ id: UUID) -> Bool { ids.contains(id) }

    /// ⌘-click. `seed` is the note already highlighted, which joins the first selection.
    mutating func toggle(_ id: UUID, seed: UUID? = nil) {
        if ids.isEmpty, let seed, seed != id { ids.insert(seed) }
        if ids.remove(id) == nil { ids.insert(id) }
        anchor = id
    }

    /// ⇧-click: everything between the anchor and `id`, in the order shown.
    mutating func extend(to id: UUID, in order: [UUID], seed: UUID? = nil) {
        guard let start = anchor ?? seed, let a = order.firstIndex(of: start), let b = order.firstIndex(of: id) else {
            toggle(id)
            return
        }
        ids.formUnion(order[min(a, b)...max(a, b)])
        anchor = start
    }

    mutating func selectAll(_ order: [UUID]) { ids = Set(order) }

    mutating func clear() { ids = []; anchor = nil }

    /// Drops notes that are no longer shown, so an action never touches something out of sight.
    mutating func keep(only visible: [UUID]) {
        ids.formIntersection(visible)
        if let anchor, !visible.contains(anchor) { self.anchor = nil }
    }
}

extension AppModel {
    var selectedSummaries: [NoteSummary] { hits.map(\.note).filter { noteSelection.contains($0.id) } }

    // MARK: Metadata

    func addLabel(_ label: String, to ids: [UUID]) async {
        guard let label = LabelNormalizer.normalize([label]).first else { return }
        await updateMetadata(of: ids) { if !$0.labels.contains(label) { $0.labels.append(label) } }
    }

    func removeLabel(_ label: String, from ids: [UUID]) async {
        await updateMetadata(of: ids) { $0.labels.removeAll { $0 == label } }
    }

    func setSticky(_ sticky: Bool, for ids: [UUID]) async {
        await updateMetadata(of: ids) { $0.sticky = sticky }
    }

    /// Open notes are changed through their session, so unsaved typing is kept.
    private func updateMetadata(of ids: [UUID], _ change: @escaping @Sendable (inout NoteMetadata) -> Void) async {
        await forEachNote(ids, failure: "couldn't be changed") { store, id in
            if let session = self.sessions[id] {
                guard session.document.canEditMetadata else { return false }
                session.updateMetadata(change)
                await session.flush()
                return !session.hasUnsavedChanges
            }
            return try await store.mutateMetadata(id) { change(&$0.metadata) }
        }
    }

    // MARK: Trash

    func confirmTrash(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        if ids.count > 1 {
            let alert = NSAlert()
            alert.messageText = "Move \(ids.count) notes to the Trash?"
            alert.informativeText = "You can restore them from the Trash."
            alert.addButton(withTitle: "Move to Trash")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task { await trash(ids) }
    }

    func trash(_ ids: [UUID]) async {
        await forEachNote(ids, failure: "couldn't be moved to the Trash") { store, id in
            await self.sessions[id]?.flush()
            self.discardEditor(for: id)
            try await store.trash(id)
            return true
        }
        noteSelection.clear()
    }

    // MARK: Locking

    func requestLock(_ ids: [UUID]) {
        let unlocked = ids.filter { summary($0)?.isLocked == false }
        guard !unlocked.isEmpty else { return }
        if !hasVault { vaultPrompts?.show(.setup, followUp: .lockMany(unlocked)); return }
        if !isVaultUnlocked { vaultPrompts?.show(.unlock, followUp: .lockMany(unlocked)); return }
        let alert = NSAlert()
        alert.messageText = unlocked.count == 1 ? "Lock this note?" : "Lock \(unlocked.count) notes?"
        alert.informativeText = "Their text will be encrypted in the notes folder and kept out of search, previews, Spotlight and reminders. Titles, tags and any pasted images stay readable."
        alert.addButton(withTitle: "Lock")
        alert.addButton(withTitle: "Cancel")
        let box = NSButton(checkboxWithTitle: "Delete earlier saved versions (they contain the readable text)", target: nil, action: nil)
        box.state = .on
        box.sizeToFit()
        alert.accessoryView = box
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let purge = box.state == .on
        Task { await lock(unlocked, purgingHistory: purge) }
    }

    func lock(_ ids: [UUID], purgingHistory: Bool) async {
        await forEachNote(ids, failure: "couldn't be locked") { store, id in
            await self.sessions[id]?.flush()
            try await store.lockNote(id, purgingHistory: purgingHistory)
            await self.sessions[id]?.diskDidChange()
            return true
        }
    }

    func requestRemoveLock(_ ids: [UUID]) {
        let locked = ids.filter { summary($0)?.isLocked == true }
        guard !locked.isEmpty else { return }
        if !isVaultUnlocked { vaultPrompts?.show(.unlock, followUp: .removeLocks(locked)); return }
        let alert = NSAlert()
        alert.messageText = locked.count == 1 ? "Remove the lock from this note?" : "Remove the lock from \(locked.count) notes?"
        alert.informativeText = "They will be saved as readable text again and will appear in search, previews and Spotlight."
        alert.addButton(withTitle: "Remove Lock")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await removeLocks(locked) }
    }

    func removeLocks(_ ids: [UUID]) async {
        await forEachNote(ids, failure: "couldn't be unlocked") { store, id in
            await self.sessions[id]?.flush()
            try await store.unlockNotePermanently(id)
            await self.sessions[id]?.diskDidChange()
            return true
        }
    }

    // MARK: Helpers

    /// Applies `work` to each note, carrying on past failures and reporting them together.
    private func forEachNote(_ ids: [UUID], failure: String, _ work: (NoteStore, UUID) async throws -> Bool) async {
        guard let store else { return }
        var failed = 0
        var reason: String?
        for id in ids {
            do { if try await !work(store, id) { failed += 1 } }
            catch { failed += 1; reason = error.localizedDescription }
        }
        refresh()
        await refreshTrashCount()
        if failed > 0 {
            lastError = "\(failed) of \(ids.count) note(s) \(failure)." + (reason.map { " \($0)" } ?? "")
        }
    }
}
