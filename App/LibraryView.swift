import SwiftUI
import ShadowCore

struct LibraryView: View {
    @Environment(LibraryModel.self) private var model
    @State private var selection: String?
    @State private var renaming: Item?
    @State private var newTitle = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                let bags = model.children(of: nil)
                if bags.isEmpty {
                    Text("No notes yet. Add a bag, or connect to your server (coming next).")
                        .foregroundStyle(.secondary)
                }
                ForEach(bags) { bag in
                    NodeRow(item: bag, renaming: $renaming)
                }
            }
            .navigationTitle("Shadow Note")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.add(.bag, under: nil) } label: { Label("New bag", systemImage: "plus") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(model.folderDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
        } detail: {
            if let page = model.item(selection), page.type == .page {
                PagePlaceholder(page: page)
            } else {
                ContentUnavailableView("Choose a page", systemImage: "doc.text",
                                       description: Text("Your notes are saved as files on this iPad."))
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Save") { if let r = renaming { model.rename(r.id, to: newTitle) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .onChange(of: renaming) { _, r in newTitle = r?.title ?? "" }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }
}

/// One entry of the tree; folders open to show what is inside.
private struct NodeRow: View {
    @Environment(LibraryModel.self) private var model
    let item: Item
    @Binding var renaming: Item?

    var body: some View {
        if item.type == .page {
            label.tag(item.id as String?)
        } else {
            DisclosureGroup {
                ForEach(model.children(of: item.id)) { child in
                    AnyView(NodeRow(item: child, renaming: $renaming))
                }
            } label: {
                label
            }
        }
    }

    private var label: some View {
        Label(item.title.isEmpty ? "Untitled" : item.title, systemImage: (item.type ?? .page).symbol)
            .foregroundStyle(item.color.flatMap(Color.init(hex:)) ?? .primary)
            .contextMenu {
                ForEach(LibraryModel.childTypes(of: item.type), id: \.self) { t in
                    Button { model.add(t, under: item.id) } label: { Label("New \(t.label.lowercased())", systemImage: t.symbol) }
                }
                Button { renaming = item } label: { Label("Rename", systemImage: "pencil") }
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
            Text(model.pageSummary(page.id)).foregroundStyle(.secondary)
            Text("Writing on the page arrives in Phase 2.").font(.footnote).foregroundStyle(.tertiary)
        }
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
