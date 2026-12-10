import SwiftUI
import ShadowCore

/// Server address, pairing code and what is stored on this iPad.
struct SettingsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("my-pc.tailnet.ts.net", text: $model.serverAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("123456-654321", text: $model.pairingCode)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                    if model.syncOn {
                        Button("Disconnect", role: .destructive) { model.disconnect() }
                    } else {
                        Button("Connect") { model.connect() }
                    }
                } header: {
                    Text("Your server")
                } footer: {
                    Text("The address and pairing code shown in the server window on your PC. Your notes go only there.")
                }

                Section("Status") {
                    LabeledContent("Sync", value: model.statusText)
                    LabeledContent("Changes waiting to send", value: "\(model.pendingCount)")
                    if model.syncOn {
                        Button("Send everything on this iPad again") { model.sendEverythingAgain() }
                    }
                }

                Section {
                    LabeledContent("Pages", value: "\(model.counts.pages)")
                    LabeledContent("PDF files", value: "\(model.counts.files)")
                    LabeledContent("Folder", value: model.folderDescription)
                } header: {
                    Text("On this iPad")
                } footer: {
                    Text("Every page is its own file in that folder, so your notes stay yours even without this app.")
                }
            }
            .navigationTitle("Sync and settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Deleted things, ready to be put back.
struct RecycleBinView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let gone = model.deletedItems()
                if gone.isEmpty {
                    Text("The recycle bin is empty.").foregroundStyle(.secondary)
                }
                ForEach(gone) { it in
                    HStack {
                        Label(it.title.isEmpty ? "Untitled" : it.title, systemImage: (it.type ?? .page).symbol)
                        Spacer()
                        Button("Restore") { model.restore(it.id) }.buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("Recycle bin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Choose where a book, section or page should go.
struct MoveView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: Item

    var body: some View {
        NavigationStack {
            List {
                let targets = model.moveTargets(for: item)
                if targets.isEmpty {
                    Text("There is nowhere else to put this.").foregroundStyle(.secondary)
                }
                ForEach(targets) { t in
                    Button {
                        model.move(item.id, into: t.id)
                        dismiss()
                    } label: {
                        HStack {
                            Label(model.path(of: t.id), systemImage: (t.type ?? .page).symbol)
                            Spacer()
                            if t.id == item.parentId { Image(systemName: "checkmark") }
                        }
                    }
                    .disabled(t.id == item.parentId)
                }
            }
            .navigationTitle("Move “\(item.title.isEmpty ? "Untitled" : item.title)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
