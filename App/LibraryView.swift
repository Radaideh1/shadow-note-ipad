import SwiftUI
import ShadowCore

struct LibraryView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var selection: String?
    @State private var renaming: Item?
    @State private var newTitle = ""
    @State private var moving: Item?
    @State private var showSettings = false
    @State private var showBin = false
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $selection) {
                let bags = model.children(of: nil)
                if bags.isEmpty {
                    Text("No notes yet. Connect to your server to bring your notes here, or add a bag.")
                        .foregroundStyle(.secondary)
                }
                ForEach(bags) { bag in
                    NodeRow(item: bag, renaming: $renaming, moving: $moving)
                }
            }
            .navigationTitle("Shadow Note")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { model.add(.bag, under: nil) } label: { Label("New bag", systemImage: "plus") }
                    Menu {
                        Button { showSettings = true } label: { Label("Sync and settings", systemImage: "gearshape") }
                        Button { showBin = true } label: { Label("Recycle bin", systemImage: "trash") }
                    } label: { Label("More", systemImage: "ellipsis.circle") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { showSettings = true } label: {
                    HStack(spacing: 8) {
                        Circle().fill(statusColor).frame(width: 9, height: 9)
                        Text(model.statusText).lineLimit(1)
                        Spacer()
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .background(.bar)
            }
        } detail: {
            if let page = model.item(selection), page.type == .page {
                PageScreen(page: page).id(page.id)
            } else {
                ContentUnavailableView("Choose a page", systemImage: "doc.text",
                                       description: Text("Your notes are saved as files on this iPad: \(model.folderDescription)."))
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showBin) { RecycleBinView() }
        .sheet(item: $moving) { item in MoveView(item: item) }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Save") { if let r = renaming { model.rename(r.id, to: newTitle) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .onChange(of: renaming) { _, r in newTitle = r?.title ?? "" }
        .onChange(of: phase) { _, p in if p == .active { model.wake() } }
        .onChange(of: selection) { _, s in if model.item(s)?.type == .page { columns = .detailOnly } }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }

    private var statusColor: Color {
        switch model.syncStatus {
        case .ok: return .green
        case .syncing, .connecting: return .yellow
        case .offline: return .orange
        case .error: return .red
        case .off: return .gray
        }
    }
}

/// One entry of the tree; folders open to show what is inside.
private struct NodeRow: View {
    @Environment(LibraryModel.self) private var model
    let item: Item
    @Binding var renaming: Item?
    @Binding var moving: Item?

    var body: some View {
        if item.type == .page {
            label.tag(item.id as String?)
        } else {
            DisclosureGroup(isExpanded: Binding(get: { !item.collapsed }, set: { model.setCollapsed(item.id, !$0) })) {
                ForEach(model.children(of: item.id)) { child in
                    AnyView(NodeRow(item: child, renaming: $renaming, moving: $moving))
                }
            } label: {
                label
            }
        }
    }

    private var icon: String {
        if item.isPDF { return "doc.richtext" }
        return (item.type ?? .page).symbol
    }

    private var label: some View {
        Label(item.title.isEmpty ? "Untitled" : item.title, systemImage: icon)
            .foregroundStyle(item.color.flatMap(Color.init(hex:)) ?? .primary)
            .contextMenu {
                ForEach(LibraryModel.childTypes(of: item.type), id: \.self) { t in
                    Button { model.add(t, under: item.id) } label: { Label("New \(t.label.lowercased())", systemImage: t.symbol) }
                }
                Button { renaming = item } label: { Label("Rename", systemImage: "pencil") }
                if item.type != .page {
                    Menu {
                        Button("No colour") { model.setColor(item.id, nil) }
                        ForEach(itemColors, id: \.hex) { c in
                            Button(c.name) { model.setColor(item.id, c.hex) }
                        }
                    } label: { Label("Colour", systemImage: "paintpalette") }
                }
                Button { model.shift(item.id, by: -1) } label: { Label("Move up", systemImage: "arrow.up") }
                Button { model.shift(item.id, by: 1) } label: { Label("Move down", systemImage: "arrow.down") }
                if item.type != .bag {
                    Button { moving = item } label: { Label("Move to…", systemImage: "folder") }
                }
                Button(role: .destructive) { model.delete(item.id) } label: { Label("Delete", systemImage: "trash") }
            }
    }
}

private struct PagePlaceholder: View {
    @Environment(LibraryModel.self) private var model
    let page: Item

    var body: some View {
        VStack(spacing: 12) {
            Text(page.title.isEmpty ? "Untitled page" : page.title).font(.largeTitle.bold())
            Text(model.path(of: page.id)).foregroundStyle(.secondary)
            Text(model.pageSummary(page.id)).foregroundStyle(.secondary)
            Text("Writing on the page arrives in Phase 2.").font(.footnote).foregroundStyle(.tertiary)
        }
        .multilineTextAlignment(.center)
        .padding()
    }
}

extension Color {
    /// `#rrggbb`
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(v >> 16 & 0xff) / 255, green: Double(v >> 8 & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
