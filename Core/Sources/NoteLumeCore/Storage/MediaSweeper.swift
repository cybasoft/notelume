import Foundation

public struct MediaCleanupReport: Sendable, Equatable {
    /// Unreferenced images moved to the media quarantine.
    public var quarantined: [String] = []
    /// Quarantined images that a note references again and that were put back.
    public var restored: [String] = []
    /// Quarantined images removed after the retention period.
    public var purged: [String] = []
    /// True when the sweep did nothing because the notes could not all be read reliably.
    public var skipped = false

    /// An unused image must be at least this old before it is set aside (covers paste-before-save and sync lag).
    public static let defaultMinimumAge: TimeInterval = 24 * 3600
    /// How long a set-aside image is kept before it is deleted; matches the default version-history age.
    public static let defaultRetention: TimeInterval = 90 * 24 * 3600

    public init() {}
}

/// Keeps `media/` free of images no note uses, without ever risking an image a note still needs.
///
/// - Only files named like the ones NoteLume writes (`<note-uuid>_<6 hex>.png`) are managed; anything
///   the user placed in `media/` themselves is never touched.
/// - An image counts as used when any note text names it: notes, conflict copies, trashed notes and
///   unsaved recovery drafts.
/// - Unused images are moved to `.trash/media/` instead of being deleted, so undo, version history and a
///   late-arriving sync can still bring them back. A quarantined image that is referenced again is
///   restored; one that stays unused past the retention period is deleted.
/// - A locked note's text is encrypted, so its image references cannot be seen. Every image named after a
///   locked note's ID therefore counts as used.
/// - If any note cannot be read (offline, still downloading from the cloud, unreadable), nothing is changed.
struct MediaSweeper: Sendable {
    let notesDirectory: URL
    let recovery: RecoveryStore

    private static let namePattern = try! NSRegularExpression(
        pattern: "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}_[0-9a-f]{6}\\.png",
        options: .caseInsensitive)

    private var mediaDirectory: URL { notesDirectory.appendingPathComponent("media", isDirectory: true) }
    private var quarantineDirectory: URL {
        notesDirectory.appendingPathComponent(FileNoteRepository.trashFolderName, isDirectory: true)
            .appendingPathComponent("media", isDirectory: true)
    }

    static func isManagedName(_ name: String) -> Bool {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = namePattern.firstMatch(in: name, range: range) else { return false }
        return match.range == range
    }

    /// Names found in note text, plus the owners of locked notes whose text cannot be searched.
    struct References {
        var names = Set<String>()
        var lockedOwnerPrefixes = Set<String>()

        func contains(_ name: String) -> Bool {
            let lower = name.lowercased()
            return names.contains(lower) || lockedOwnerPrefixes.contains { lower.hasPrefix($0) }
        }
    }

    static func referencedNames(in text: String) -> Set<String> {
        let ns = text as NSString
        var names = Set<String>()
        for match in namePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            names.insert(ns.substring(with: match.range).lowercased())
        }
        return names
    }

    // MARK: Sweep

    func sweep(minimumAge: TimeInterval = MediaCleanupReport.defaultMinimumAge, retention: TimeInterval = MediaCleanupReport.defaultRetention,
               now: Date = Date()) -> MediaCleanupReport {
        var report = MediaCleanupReport()
        guard let referenced = collectReferences() else { report.skipped = true; return report }
        let fm = FileManager.default

        for url in managedFiles(in: quarantineDirectory) {
            let name = url.lastPathComponent
            if referenced.contains(name) {
                let destination = mediaDirectory.appendingPathComponent(name)
                guard !fm.fileExists(atPath: destination.path) else { continue }
                try? fm.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
                if (try? fm.moveItem(at: url, to: destination)) != nil { report.restored.append(name) }
            } else if now.timeIntervalSince(modified(url)) > retention {
                if (try? fm.removeItem(at: url)) != nil { report.purged.append(name) }
            }
        }

        for url in managedFiles(in: mediaDirectory) {
            let name = url.lastPathComponent
            guard !referenced.contains(name), now.timeIntervalSince(modified(url)) > minimumAge else { continue }
            if quarantine(url, now: now) { report.quarantined.append(name) }
        }
        return report
    }

    /// Deletes the images that belonged to permanently deleted notes, except any another note still uses.
    func removeImages(ownedBy noteIDs: [UUID]) {
        guard !noteIDs.isEmpty, let referenced = collectReferences() else { return }
        let prefixes = noteIDs.map { $0.uuidString.lowercased() + "_" }
        for url in managedFiles(in: mediaDirectory) {
            let name = url.lastPathComponent.lowercased()
            guard prefixes.contains(where: name.hasPrefix), !referenced.contains(name) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: Helpers

    private func quarantine(_ url: URL, now: Date) -> Bool {
        let fm = FileManager.default
        let destination = quarantineDirectory.appendingPathComponent(url.lastPathComponent)
        do {
            try fm.createDirectory(at: quarantineDirectory, withIntermediateDirectories: true)
            if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            try fm.moveItem(at: url, to: destination)
            // The retention period counts from the moment the image was set aside.
            try? fm.setAttributes([.modificationDate: now], ofItemAtPath: destination.path)
            return true
        } catch {
            return false
        }
    }

    private func managedFiles(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { Self.isManagedName($0.lastPathComponent) }
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
    }

    /// Every image name any note text mentions, or nil when the notes cannot all be read reliably.
    private func collectReferences() -> References? {
        var references = References()
        for directory in [notesDirectory, notesDirectory.appendingPathComponent(FileNoteRepository.trashFolderName, isDirectory: true)] {
            guard let found = referencedNames(inNotesAt: directory) else { return nil }
            references.names.formUnion(found.names)
            references.lockedOwnerPrefixes.formUnion(found.lockedOwnerPrefixes)
        }
        for draft in recovery.allDrafts() { references.names.formUnion(Self.referencedNames(in: draft.text)) }
        return references
    }

    private func referencedNames(inNotesAt directory: URL) -> References? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory) else {
            return directory == notesDirectory ? nil : References()
        }
        guard isDirectory.boolValue, let urls = try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey, .ubiquitousItemDownloadingStatusKey])
        else { return nil }
        var found = References()
        for url in urls {
            let name = url.lastPathComponent
            // A cloud placeholder means a note that has not downloaded yet, so its images look unused.
            if name.hasPrefix("."), name.hasSuffix(".icloud") { return nil }
            guard name.lowercased().hasSuffix("." + NoteFileName.fileExtension), !name.hasPrefix(".") else { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .ubiquitousItemDownloadingStatusKey])
            if values?.isDirectory == true { continue }
            if let status = values?.ubiquitousItemDownloadingStatus, status != .current { return nil }
            guard let data = try? FileNoteRepository.coordinatedRead(url), let text = String(data: data, encoding: .utf8)
            else { return nil }
            found.names.formUnion(Self.referencedNames(in: text))
            if let id = NoteFileName.id(fromFilename: name),
               NoteDocument(text: text, filenameID: id).isLocked {
                found.lockedOwnerPrefixes.insert(id.uuidString.lowercased() + "_")
            }
        }
        return found
    }
}
