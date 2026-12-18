import AppKit
import Foundation
import Observation
import NoteLumeCore

enum EditorMode: String, CaseIterable, Identifiable {
    case visual, source
    var id: String { rawValue }
    var title: String { self == .visual ? "Preview (rendered Markdown)" : "Edit (raw Markdown)" }
}

enum CollectionLayout: String, CaseIterable, Identifiable {
    case stacked, tiled
    var id: String { rawValue }
    var title: String { self == .stacked ? "Stacked" : "Tiled" }
}

enum NoteOpenMode: String, CaseIterable, Identifiable {
    case windows, library
    var id: String { rawValue }
    var title: String { self == .windows ? "Separate windows" : "App window" }
}

/// How much of a note's color a window shows: none, only as accents on a neutral window, or as the whole background.
enum NoteColorMode: String, CaseIterable, Identifiable {
    case off, accent, full
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "Off"
        case .accent: "Accent"
        case .full: "Full"
        }
    }
}

@MainActor
enum CodeFont {
    static let families: [String] = NSFontManager.shared.availableFontFamilies.filter { family in
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 13)?.isFixedPitch == true
    }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    static func font(family: String, size: Double) -> NSFont {
        let size = CGFloat(size.isFinite ? min(24, max(10, size)) : 13)
        if !family.isEmpty,
            let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
        {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }
}

enum StickyPlacement: String, CaseIterable, Identifiable {
    case remember, cascade, nearCursor, topRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .remember: "Where it was last time"
        case .cascade: "Cascade from the previous note"
        case .nearCursor: "Near the mouse pointer"
        case .topRight: "Top-right corner of the screen"
        }
    }
}

enum RecentNoteSort: String, CaseIterable, Identifiable {
    case updated, created, title
    var id: String { rawValue }
    var title: String {
        switch self {
        case .updated: "Recently updated"
        case .created: "Recently created"
        case .title: "Title (A-Z)"
        }
    }

    var searchSort: SearchSort {
        switch self {
        case .updated: .updated
        case .created: .created
        case .title: .title
        }
    }
}

struct HotKeySpec: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32      // Carbon modifier mask
    var display: String        // e.g. "⌃⌥N"
}

/// Preferences that belong to *this Mac*, stored in the local SQLite database
/// (requirements §3, §6, §8). Nothing here is written to the notes folder or synced.
@MainActor
@Observable
final class DeviceSettings {
    @ObservationIgnored private let index: NoteIndex

    var editorMode: EditorMode { didSet { save("editorMode", editorMode.rawValue) } }
    var noteOpenMode: NoteOpenMode { didSet { save("noteOpenMode", noteOpenMode.rawValue) } }
    /// The app window defaults to Accent; stickies and other note windows default to Full.
    var appWindowColorMode: NoteColorMode { didSet { save("appWindowColorMode", appWindowColorMode.rawValue) } }
    var noteWindowColorMode: NoteColorMode { didSet { save("noteWindowColorMode", noteWindowColorMode.rawValue) } }
    var defaultNoteColor: String? { didSet { save("defaultNoteColor", defaultNoteColor ?? "") } }
    var defaultTextColor: String? { didSet { save("defaultTextColor", defaultTextColor ?? "") } }
    var codeFontFamily: String { didSet { save("codeFontFamily", codeFontFamily) } }
    var codeFontSize: Double { didSet { save("codeFontSize", String(codeFontSize)) } }
    var layout: CollectionLayout { didSet { save("layout", layout.rawValue) } }
    var tileSize: Double { didSet { save("tileSize", String(tileSize)) } }
    var showPreviews: Bool { didSet { save("showPreviews", showPreviews ? "1" : "0") } }
    var stickyAlwaysOnTop: Bool { didSet { save("stickyAlwaysOnTop", stickyAlwaysOnTop ? "1" : "0") } }
    var fadeWhenUnfocused: Bool { didSet { save("fadeWhenUnfocused", fadeWhenUnfocused ? "1" : "0") } }
    var menuBarRecentCount: Int { didSet { save("menuBarRecentCount", String(min(20, max(5, menuBarRecentCount)))) } }
    var menuBarRecentSort: RecentNoteSort { didSet { save("menuBarRecentSort", menuBarRecentSort.rawValue) } }
    /// Order of the library grid and the app-window notes list (a search still ranks by relevance).
    var librarySort: RecentNoteSort { didSet { save("librarySort", librarySort.rawValue) } }
    var stickyPlacement: StickyPlacement { didSet { save("stickyPlacement", stickyPlacement.rawValue) } }
    var showInDock: Bool { didSet { save("showInDock", showInDock ? "1" : "0") } }
    /// Minutes of inactivity before locked notes lock again; 0 keeps them unlocked until the app quits.
    var vaultAutoLockMinutes: Int { didSet { save("vaultAutoLockMinutes", String(max(0, vaultAutoLockMinutes))) } }
    /// Offer Touch ID / login password to unlock (this Mac only).
    var vaultBiometricsEnabled: Bool { didSet { save("vaultBiometricsEnabled", vaultBiometricsEnabled ? "1" : "0") } }
    var spotlightEnabled: Bool { didSet { save("spotlightEnabled", spotlightEnabled ? "1" : "0") } }
    var newNoteHotKey: HotKeySpec? { didSet { saveJSON("hotkey.newNote", newNoteHotKey) } }
    var searchHotKey: HotKeySpec? { didSet { saveJSON("hotkey.search", searchHotKey) } }

    init(index: NoteIndex) {
        self.index = index
        func get(_ k: String) -> String? { (try? index.setting(k)) ?? nil }
        editorMode = EditorMode(rawValue: get("editorMode") ?? "") ?? .visual
        noteOpenMode = NoteOpenMode(rawValue: get("noteOpenMode") ?? "") ?? .windows
        appWindowColorMode = NoteColorMode(rawValue: get("appWindowColorMode") ?? "") ?? .accent
        noteWindowColorMode = NoteColorMode(rawValue: get("noteWindowColorMode") ?? "") ?? .full
        defaultNoteColor = get("defaultNoteColor").flatMap { $0.isEmpty ? nil : $0 }
        defaultTextColor = get("defaultTextColor").flatMap { $0.isEmpty ? nil : $0 }
        codeFontFamily = get("codeFontFamily") ?? ""
        let fontSize = Double(get("codeFontSize") ?? "13") ?? 13
        codeFontSize = fontSize.isFinite ? min(24, max(10, fontSize)) : 13
        layout = CollectionLayout(rawValue: get("layout") ?? "") ?? .tiled
        tileSize = Double(get("tileSize") ?? "") ?? 200
        showPreviews = (get("showPreviews") ?? "1") == "1"
        stickyAlwaysOnTop = (get("stickyAlwaysOnTop") ?? "1") == "1"
        fadeWhenUnfocused = (get("fadeWhenUnfocused") ?? "0") == "1"
        menuBarRecentCount = min(20, max(5, Int(get("menuBarRecentCount") ?? "6") ?? 6))
        menuBarRecentSort = RecentNoteSort(rawValue: get("menuBarRecentSort") ?? "") ?? .updated
        librarySort = RecentNoteSort(rawValue: get("librarySort") ?? "") ?? .updated
        stickyPlacement = StickyPlacement(rawValue: get("stickyPlacement") ?? "") ?? .remember
        showInDock = (get("showInDock") ?? "1") == "1"
        spotlightEnabled = (get("spotlightEnabled") ?? "1") == "1"
        vaultAutoLockMinutes = max(0, Int(get("vaultAutoLockMinutes") ?? "15") ?? 15)
        vaultBiometricsEnabled = (get("vaultBiometricsEnabled") ?? "0") == "1"
        newNoteHotKey = Self.decode(get("hotkey.newNote")) ?? HotKeySpec(keyCode: 45, modifiers: Self.controlOption, display: "⌃⌥N")
        searchHotKey = Self.decode(get("hotkey.search")) ?? HotKeySpec(keyCode: 3, modifiers: Self.controlOption, display: "⌃⌥F")
    }

    static let controlOption: UInt32 = 0x1000 | 0x0800   // controlKey | optionKey

    private func save(_ key: String, _ value: String) { try? index.setSetting(key, value) }

    private func saveJSON(_ key: String, _ spec: HotKeySpec?) {
        if let spec, let data = try? JSONEncoder().encode(spec), let s = String(data: data, encoding: .utf8) {
            try? index.setSetting(key, s)
        } else {
            try? index.setSetting(key, "none")
        }
    }

    private static func decode(_ s: String?) -> HotKeySpec? {
        guard let s, s != "none", let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(HotKeySpec.self, from: d)
    }
}
