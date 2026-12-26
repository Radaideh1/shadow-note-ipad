import SwiftUI
import ShadowCore

/// Server address, pairing code and what is stored on this iPad.
struct SettingsView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var theme = ThemeStore.shared

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 14)], spacing: 14) {
                        ForEach(ThemeMode.allCases) { m in
                            ThemeCard(mode: m, on: theme.mode == m) { withAnimation(.easeInOut(duration: 0.2)) { theme.setMode(m) } }
                        }
                    }
                    .padding(.vertical, 6)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Accent colour")
                        HStack(spacing: 10) {
                            ForEach(ThemeStore.accents, id: \.hex) { a in
                                Button { theme.setAccent(a.hex) } label: {
                                    Circle().fill(Color(hex: a.hex) ?? .gray)
                                        .frame(width: 30, height: 30)
                                        .overlay(Circle().stroke(Color.primary.opacity(theme.accentHex == a.hex ? 0.9 : 0), lineWidth: 2.5).padding(-4))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(a.name)
                                .accessibilityAddTraits(theme.accentHex == a.hex ? .isSelected : [])
                            }
                            ColorPicker("Custom accent colour", selection: Binding(get: { Theme.accent }, set: { theme.setAccent($0.hexString) }),
                                        supportsOpacity: false)
                                .labelsHidden()
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Pages without a colour of their own follow the look: white in Light, black in Black & grey. Ink in the paper's colour changes with it.")
                }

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
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// A small picture of a look: top bar, side pane and a ruled page with some ink.
private struct ThemeCard: View {
    let mode: ThemeMode
    let on: Bool
    let pick: () -> Void

    var body: some View {
        let p = Palette.of(mode)
        let accent = Color(hex: ThemeStore.accent(for: mode)) ?? Theme.accent
        Button(action: pick) {
            VStack(spacing: 7) {
                VStack(spacing: 0) {
                    Rectangle().fill(Color(rgb: p.rib)).frame(height: 12)
                        .overlay(Capsule().fill(accent).frame(width: 22, height: 6))
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(rgb: p.pane)).frame(width: Skin.all[mode] == nil ? 26 : 40)
                            .overlay { if let s = Skin.all[mode] {
                                    Color.clear.overlay { Image(s.art.isEmpty ? "SpacePlanet" : s.wallImage ?? "SkinFoot" + s.art).resizable().scaledToFill() }.clipped()
                                } }
                        ZStack {
                            Rectangle().fill(Color(rgb: p.paper))
                            VStack(spacing: 9) {
                                ForEach(0..<4, id: \.self) { _ in Rectangle().fill(Color(rgb: 0x4f8ff7).opacity(0.35)).frame(height: 1) }
                            }
                            .padding(.horizontal, 6)
                            Path { path in
                                path.move(to: CGPoint(x: 12, y: 30)); path.addCurve(to: CGPoint(x: 60, y: 26), control1: CGPoint(x: 26, y: 14), control2: CGPoint(x: 40, y: 42))
                            }
                            .stroke(Color(rgb: p.scheme == .light ? 0x1d1d1f : 0xf2f2f2), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        }
                    }
                }
                .frame(width: 104, height: 70)
                .overlay { if let s = Skin.all[mode] { RoundedRectangle(cornerRadius: 9).strokeBorder(s.edgeFill, lineWidth: 3) } }
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Theme.accent : Color.secondary.opacity(0.35), lineWidth: on ? 2.5 : 1))
                Text(mode.label).font(.system(size: 13, weight: on ? .semibold : .regular))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.label)
        .accessibilityAddTraits(on ? .isSelected : [])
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
