import AppKit
import NoteLumeCore
import SwiftUI

/// Menu items that act on every selected note; shared by the action bar and the cards' context menu.
struct BulkActionItems: View {
    let model: AppModel

    private var notes: [NoteSummary] { model.selectedSummaries }
    private var ids: [UUID] { notes.map(\.id) }

    var body: some View {
        Menu("Add Tag") {
            ForEach(model.labelCounts) { lc in
                Button(lc.label) { let ids = ids; Task { await model.addLabel(lc.label, to: ids) } }
            }
            if !model.labelCounts.isEmpty { Divider() }
            Button("New Tag…", action: promptForTag)
        }
        let present = Array(Set(notes.flatMap(\.labels))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        Menu("Remove Tag") {
            ForEach(present, id: \.self) { label in
                Button(label) { let ids = ids; Task { await model.removeLabel(label, from: ids) } }
            }
        }
        .disabled(present.isEmpty)
        Divider()
        Button("Make Sticky") { let ids = ids; Task { await model.setSticky(true, for: ids) } }
            .disabled(notes.allSatisfy(\.sticky))
        Button("Unpin from Sticky") { let ids = ids; Task { await model.setSticky(false, for: ids) } }
            .disabled(!notes.contains(where: \.sticky))
        Divider()
        Button("Lock…") { model.requestLock(ids) }
            .disabled(notes.allSatisfy(\.isLocked))
        Button("Remove Lock…") { model.requestRemoveLock(ids) }
            .disabled(!notes.contains(where: \.isLocked))
        Divider()
        Button("Move to Trash", role: .destructive) { model.confirmTrash(ids) }
    }

    private func promptForTag() {
        let ids = ids
        let alert = NSAlert()
        alert.messageText = ids.count == 1 ? "Add a tag" : "Add a tag to \(ids.count) notes"
        alert.addButton(withTitle: "Add Tag")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Tag"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let label = field.stringValue
        Task { await model.addLabel(label, to: ids) }
    }
}

/// Shown above the notes while any are selected.
struct BulkActionBar: View {
    let model: AppModel
    let visible: [UUID]

    var body: some View {
        HStack(spacing: 8) {
            Text("\(model.noteSelection.count) selected").font(.callout.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("All") { model.noteSelection.selectAll(visible) }
                .help("Select all shown notes (⌘A)")
                .disabled(model.noteSelection.count == visible.count)
            Menu("Actions") { BulkActionItems(model: model) }
                .fixedSize()
            Button { model.confirmTrash(model.selectedSummaries.map(\.id)) } label: { Image(systemName: "trash") }
                .help("Move to Trash")
                .accessibilityLabel("Move selected notes to Trash")
            Button { model.noteSelection.clear() } label: { Image(systemName: "xmark") }
                .keyboardShortcut(.cancelAction)
                .help("Clear selection (Esc)")
                .accessibilityLabel("Clear selection")
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
