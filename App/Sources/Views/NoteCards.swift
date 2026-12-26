import NoteLumeCore
import SwiftUI

/// Stacked (compact cards) or tiled (grid) presentation of notes.
struct NoteCollectionView: View {
    let model: AppModel
    let hits: [SearchHit]

    var body: some View {
        let settings = model.settings
        let order = hits.map(\.id)
        ScrollView {
            if settings?.layout == .tiled {
                let size = settings?.tileSize ?? 200
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size * 1.6), spacing: 12)], spacing: 12) {
                    ForEach(hits) { hit in
                        NoteCard(model: model, hit: hit, tiled: true, showPreview: settings?.showPreviews ?? true, order: order)
                            .frame(height: max(115, size * 0.64))
                    }
                }
                .padding(14)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(hits) { hit in
                        NoteCard(model: model, hit: hit, tiled: false, showPreview: settings?.showPreviews ?? true, order: order)
                    }
                }
                .padding(14)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let settings, settings.layout == .tiled {
                HStack {
                    Image(systemName: "square.grid.3x3").foregroundStyle(.secondary)
                    Slider(value: Binding(get: { settings.tileSize }, set: { settings.tileSize = $0 }), in: 140...340).frame(width: 140)
                    Toggle("Previews", isOn: Binding(get: { settings.showPreviews }, set: { settings.showPreviews = $0 })).toggleStyle(.checkbox)
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.bar)
            }
        }
    }
}

struct NoteCard: View {
    let model: AppModel
    let hit: SearchHit
    let tiled: Bool
    let showPreview: Bool
    var inSidebar = false
    /// The notes as listed, for ⇧-click ranges.
    var order: [UUID] = []
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    private var note: NoteSummary { hit.note }
    private var isChosen: Bool { model.noteSelection.contains(note.id) }

    /// ⌘ and ⇧ build a selection; a plain click drops it and opens the note.
    private func click() {
        let modifiers = NSEvent.modifierFlags
        let seed = inSidebar ? model.selectedNoteID : nil
        if modifiers.contains(.command) {
            model.noteSelection.toggle(note.id, seed: seed)
        } else if modifiers.contains(.shift) {
            model.noteSelection.extend(to: note.id, in: order, seed: seed)
        } else {
            model.noteSelection.clear()
            model.openNote(note.id)
        }
    }

    var body: some View {
        let bg = NSColor(hex: note.color)
        let fg = Color.primary
        let tint = bg.map { Color(nsColor: $0) } ?? Color.accentColor
        let accent = bg.map {
            Color(nsColor: colorScheme == .light ? ($0.blended(withFraction: 0.55, of: .black) ?? $0) : $0)
        } ?? Color.accentColor

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if note.sticky { Image(systemName: "pin.fill").font(.caption).foregroundStyle(fg.opacity(0.7)) }
                Text(note.title).font(.headline).foregroundStyle(bg == nil ? fg : accent)
                    .lineLimit(tiled ? 2 : 1)
                Spacer(minLength: 4)
                if !note.isDownloaded { Image(systemName: "icloud.and.arrow.down").help("Downloading from cloud storage…") }
                if !note.issues.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(note.issues.map(\.message).joined(separator: "\n")) }
            }
            if let snippet = hit.snippet, !snippet.isEmpty {
                Text(Self.highlighted(snippet)).font(.callout).lineLimit(tiled ? 4 : 2).opacity(0.85)
            } else if note.isLocked {
                Label("Locked", systemImage: "lock.fill").font(.callout).opacity(0.6)
            } else if showPreview, !note.preview.isEmpty {
                Text(note.preview).font(.callout).lineLimit(tiled ? 5 : 2).opacity(0.75)
            }
            if tiled { Spacer(minLength: 0) }
            HStack(spacing: 6) {
                NoteCardLabels(labels: note.labels, foreground: fg)
                Spacer(minLength: 0)
                if let r = note.reminder {
                    if tiled {
                        Image(systemName: "bell")
                            .font(.caption2)
                            .foregroundStyle(r < Date() ? .red : fg.opacity(0.7))
                            .help(r.formatted(date: .abbreviated, time: .shortened))
                            .accessibilityLabel("Reminder: \(r.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Label(r.formatted(date: .abbreviated, time: .shortened), systemImage: "bell")
                            .font(.caption2)
                            .foregroundStyle(r < Date() ? .red : fg.opacity(0.7))
                    }
                } else if !tiled {
                    Text(note.updated.formatted(.relative(presentation: .named))).font(.caption2).opacity(0.55)
                }
            }
        }
        .foregroundStyle(fg)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: tiled ? .infinity : nil, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color(nsColor: .controlBackgroundColor))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(tint.opacity(bg == nil ? 0 : (colorScheme == .dark ? 0.12 : 0.15)))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(accent.opacity(bg == nil ? 0.15 : 0.3), lineWidth: 1)
        }
        .overlay {
            // The selected note in the list keeps a colored left edge, clipped to the card's rounded corners.
            if inSidebar && model.selectedNoteID == note.id {
                Rectangle().fill(accent)
                    .frame(width: 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .overlay {
            if isChosen {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.12))
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovering = $0 }
        .onTapGesture { click() }
        .contextMenu {
            if isChosen && model.noteSelection.count > 1 {
                Text("\(model.noteSelection.count) notes selected")
                BulkActionItems(model: model)
            } else {
                menu
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var menu: some View {
        Button("Open") { model.openNote(note.id) }
        Button(isChosen ? "Deselect" : "Select") { model.noteSelection.toggle(note.id) }
        Button(note.sticky ? "Unpin from Sticky" : "Make Sticky") { model.setSticky(note.id, !note.sticky) }
        Menu("Tags") {
            ForEach(model.labelCounts) { lc in
                Button { model.toggleLabel(lc.label, on: note.id) } label: {
                    if note.labels.contains(lc.label) { Label(lc.label, systemImage: "checkmark") } else { Text(lc.label) }
                }
            }
        }
        Button("Show in Finder") {
            if let dir = model.folderURL {
                NSWorkspace.shared.activateFileViewerSelecting([dir.appendingPathComponent(NoteFileName.filename(for: note.id))])
            }
        }
        Divider()
        if note.isLocked {
            Button("Remove Lock…") { model.requestRemoveLock(note.id) }
        } else {
            Button("Lock Note…") { model.requestLock(note.id) }
        }
        Button("Move to Trash", role: .destructive) { model.trash(note.id) }
    }

    static func highlighted(_ snippet: String) -> AttributedString {
        var result = AttributedString()
        var highlighting = false
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            var part = AttributedString(buffer)
            if highlighting { part.font = .callout.bold(); part.backgroundColor = .yellow.opacity(0.35) }
            result += part
            buffer = ""
        }
        for ch in snippet {
            if String(ch) == SearchHit.highlightStart { flush(); highlighting = true }
            else if String(ch) == SearchHit.highlightEnd { flush(); highlighting = false }
            else { buffer.append(ch) }
        }
        flush()
        return result
    }
}

struct NoteCardLabels: View {
    let labels: [String]
    let foreground: Color

    var body: some View {
        if let first = labels.first {
            ViewThatFits(in: .horizontal) {
                ForEach((1...min(3, labels.count)).reversed(), id: \.self) { count in
                    HStack(spacing: 4) {
                        ForEach(labels.prefix(count), id: \.self) { label in
                            tag(label)
                        }
                        overflow(after: count)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                }
                HStack(spacing: 4) {
                    tag(first).layoutPriority(1)
                    overflow(after: 1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tags: \(labels.joined(separator: ", "))")
        }
    }

    private func tag(_ label: String) -> some View {
        Text(label)
            .font(.caption2)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(foreground.opacity(0.85))
            .background(foreground.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
            .help(label)
    }

    @ViewBuilder private func overflow(after count: Int) -> some View {
        if labels.count > count {
            Text("+\(labels.count - count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(foreground.opacity(0.6))
                .fixedSize()
                .help(labels.dropFirst(count).joined(separator: ", "))
        }
    }
}
