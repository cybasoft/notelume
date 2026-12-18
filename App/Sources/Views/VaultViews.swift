import AppKit
import NoteLumeCore
import SwiftUI

/// Shows the set-up and unlock dialogs in their own small window, so they work from any note window,
/// the library or the menu bar without depending on which window is frontmost.
@MainActor
final class VaultPromptPresenter {
    enum Kind { case setup, unlock }

    private unowned let model: AppModel
    private var panel: NSPanel?

    init(model: AppModel) { self.model = model }

    func show(_ kind: Kind, followUp: VaultFollowUp) {
        panel?.close()
        let view = VaultPromptView(model: model, kind: kind, followUp: followUp) { [weak self] in
            self?.panel?.close()
            self?.panel = nil
        }
        let host = NSHostingController(rootView: view)
        let panel = NSPanel(contentViewController: host)
        panel.title = kind == .setup ? "Set Up Locked Notes" : "Unlock Notes"
        panel.styleMask = [.titled, .closable]
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.center()
        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
}

/// Passphrase entry with Touch ID and recovery-code fallbacks. Used in the unlock window and inside a locked note.
struct UnlockForm: View {
    let model: AppModel
    var compact = false
    var onUnlocked: () -> Void = {}

    @State private var passphrase = ""
    @State private var recoveryCode = ""
    @State private var useRecovery = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 10) {
            if useRecovery {
                TextField("Recovery code", text: $recoveryCode)
                    .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                    .focused($focused).onSubmit(submit)
            } else {
                SecureField("Passphrase", text: $passphrase)
                    .textFieldStyle(.roundedBorder).focused($focused).onSubmit(submit)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center) }
            HStack {
                Button(working ? "Unlocking…" : "Unlock", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || (useRecovery ? recoveryCode.isEmpty : passphrase.isEmpty))
                if model.biometricsAvailable {
                    Button { Task { await biometrics() } } label: { Label("Touch ID", systemImage: "touchid") }
                        .disabled(working)
                }
            }
            Button(useRecovery ? "Use passphrase instead" : "Forgot passphrase? Use recovery code") {
                useRecovery.toggle(); error = nil
            }
            .buttonStyle(.link).font(.caption)
        }
        .frame(maxWidth: compact ? 280 : 320)
        .onAppear {
            focused = true
            if model.biometricsAvailable { Task { await biometrics() } }
        }
    }

    private func submit() {
        guard !working else { return }
        working = true; error = nil
        Task {
            defer { working = false }
            do {
                if useRecovery { try await model.unlockVault(recoveryCode: recoveryCode) }
                else { try await model.unlockVault(passphrase: passphrase) }
                passphrase = ""; recoveryCode = ""
                onUnlocked()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func biometrics() async {
        if await model.unlockVaultWithBiometrics() { onUnlocked() }
    }
}

/// Shown in place of the editor while a locked note cannot be read. No note text is in this view.
struct LockedNoteView: View {
    let model: AppModel
    let hasVault: Bool

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary)
            Text("This note is locked").font(.title3.bold())
            if hasVault {
                Text("Enter your passphrase to read and edit it.").foregroundStyle(.secondary)
                UnlockForm(model: model, compact: true)
            } else {
                Text("The vault file for this notes folder was not found. If it is still syncing, wait a moment and reopen the note.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 300)
                Button("Check Again") { model.reloadVaultState() }
            }
            Spacer()
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct VaultPromptView: View {
    let model: AppModel
    let kind: VaultPromptPresenter.Kind
    let followUp: VaultFollowUp
    let close: () -> Void

    @State private var passphrase = ""
    @State private var confirm = ""
    @State private var working = false
    @State private var error: String?
    @State private var recoveryCode: String?
    @State private var savedCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let recoveryCode {
                recoveryStep(recoveryCode)
            } else if kind == .setup {
                setupStep
            } else {
                Label("Unlock locked notes", systemImage: "lock.open").font(.title3.bold())
                UnlockForm(model: model) {
                    let next = followUp
                    close()
                    model.finish(next)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    private var setupStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Set up locked notes", systemImage: "lock.shield").font(.title3.bold())
            Text("Choose one passphrase for all your locked notes. Their text is encrypted with it in your notes folder, so it works on every Mac that syncs that folder.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Passphrase (at least 8 characters)", text: $passphrase).textFieldStyle(.roundedBorder)
            SecureField("Confirm passphrase", text: $confirm).textFieldStyle(.roundedBorder)
                .onSubmit(create)
            Label("If you lose both the passphrase and the recovery code you'll get next, locked notes cannot be recovered by anyone.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                Button(working ? "Creating…" : "Continue", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || passphrase.count < 8 || passphrase != confirm)
            }
        }
    }

    private func recoveryStep(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Save your recovery code", systemImage: "key.fill").font(.title3.bold())
            Text("This code unlocks your notes if you forget the passphrase. It is shown only once. Store it somewhere safe, such as a password manager.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(code).font(.system(.body, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                .padding(10).frame(maxWidth: .infinity).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Button("Copy Code") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
            }
            Toggle("I've saved my recovery code", isOn: $savedCode)
            HStack {
                Spacer()
                Button("Done") {
                    self.recoveryCode = nil
                    let next = followUp
                    close()
                    model.finish(next)
                }
                .keyboardShortcut(.defaultAction).disabled(!savedCode)
            }
        }
    }

    private func create() {
        guard !working, passphrase.count >= 8, passphrase == confirm else { return }
        working = true; error = nil
        Task {
            defer { working = false }
            do { recoveryCode = try await model.createVault(passphrase: passphrase) }
            catch { self.error = error.localizedDescription }
        }
    }
}

/// Settings tab for locked notes.
struct LockedNotesSettings: View {
    @Bindable var model: AppModel
    @Bindable var settings: DeviceSettings
    @State private var newPassphrase = ""
    @State private var confirm = ""
    @State private var message: String?
    @State private var changing = false

    var body: some View {
        Form {
            Section("Vault") {
                if !model.hasVault {
                    Text("Lock notes that hold sensitive text. Their content is encrypted in your notes folder; titles and tags stay searchable.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Set Up Locked Notes…") { model.vaultPrompts?.show(.setup, followUp: .none) }
                } else if model.isVaultUnlocked {
                    LabeledContent("Status") {
                        Label(model.vaultLocksAt.map { "Unlocked until \($0.formatted(date: .omitted, time: .shortened))" } ?? "Unlocked until you quit",
                              systemImage: "lock.open")
                    }
                    Button("Lock Now") { Task { await model.lockVault() } }
                } else {
                    LabeledContent("Status") { Label("Locked", systemImage: "lock.fill") }
                    Button("Unlock…") { model.vaultPrompts?.show(.unlock, followUp: .none) }
                }
            }
            if model.hasVault {
                Section("Lock automatically") {
                    Picker("Lock again after", selection: $settings.vaultAutoLockMinutes) {
                        Text("1 minute of inactivity").tag(1)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("1 hour").tag(60)
                        Text("Only when I quit NoteLume").tag(0)
                    }
                    .onChange(of: settings.vaultAutoLockMinutes) { _, _ in model.noteVaultActivity() }
                    Text("Locked notes also lock when your Mac sleeps or the screen locks.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Unlock with Touch ID or my Mac password", isOn: Binding(
                        get: { settings.vaultBiometricsEnabled },
                        set: { model.setBiometricUnlock($0) }))
                    .disabled(!VaultKeychain.isAvailable || !model.isVaultUnlocked)
                    Text("Needs the vault unlocked once to turn on. Applies to this Mac only; other Macs use the passphrase.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Passphrase") {
                    SecureField("New passphrase (at least 8 characters)", text: $newPassphrase)
                    SecureField("Confirm new passphrase", text: $confirm)
                    Button(changing ? "Changing…" : "Change Passphrase") {
                        changing = true
                        Task {
                            defer { changing = false }
                            do {
                                try await model.changeVaultPassphrase(to: newPassphrase)
                                newPassphrase = ""; confirm = ""; message = "Passphrase changed. Your recovery code still works."
                            } catch { message = error.localizedDescription }
                        }
                    }
                    .disabled(changing || !model.isVaultUnlocked || newPassphrase.count < 8 || newPassphrase != confirm)
                    if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("What is protected") {
                Text("The text of each locked note is encrypted. Titles, tags, colors, reminder times and pasted images are not. Locked notes never appear in previews, Spotlight, reminder text or search results' excerpts, and their text is not searchable. Copies already in cloud-provider history or Time Machine backups are outside NoteLume's control.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
