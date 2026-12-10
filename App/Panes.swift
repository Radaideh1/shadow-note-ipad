import SwiftUI
import ShadowCore

// MARK: - Bags pane (bags → book groups → books)

struct BagsPane: View {
    @Environment(LibraryModel.self) private var model
    let bookId: String
    let open: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Bags").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.mute)
                Spacer()
                Button { _ = model.add(.bag, under: nil) } label: { Image(systemName: "plus").frame(width: 34, height: 34) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New bag")
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.top, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let bags = model.children(of: nil)
                    if bags.isEmpty {
                        Tip("No bags yet. Press + above to make your first bag, or connect to your server in Settings.")
                    }
                    ForEach(bags) { bag in
                        TreeNode(item: bag, depth: 0, bookId: bookId, open: open)
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 20)
            }
        }
    }
}

private struct TreeNode: View {
    @Environment(LibraryModel.self) private var model
    let item: Item
    let depth: Int
    let bookId: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            row
            if item.type != .book && !item.collapsed {
                let kids = model.children(of: item.id)
                if kids.isEmpty {
                    Tip(item.type == .bag ? "Empty bag. Use ⋯ to add a book." : "Empty group. Use ⋯ to add a book.")
                        .padding(.leading, CGFloat(depth + 1) * 14)
                }
                ForEach(kids) { k in
                    AnyView(TreeNode(item: k, depth: depth + 1, bookId: bookId, open: open))
                }
            }
        }
    }

    private var tint: Color { item.color.flatMap(Color.init(hex:)) ?? Theme.mute }

    private var row: some View {
        let isBook = item.type == .book
        let active = isBook && item.id == bookId
        return HStack(spacing: 7) {
            if !isBook {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(item.collapsed ? 0 : 90))
                    .foregroundStyle(Theme.mute)
                    .frame(width: 18)
            }
            Image(systemName: item.type == .bag ? "bag.fill" : item.type == .group ? (item.collapsed ? "folder.fill" : "folder") : "book.closed.fill")
                .foregroundStyle(tint)
                .frame(width: 20)
            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(.system(size: 14.5, weight: item.type == .bag ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
            Menu { ItemMenu(item: item) } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 30, height: 30)
            }
        }
        .padding(.leading, CGFloat(depth) * 14 + (isBook ? 10 : 4))
        .padding(.trailing, 4)
        .frame(minHeight: 38)
        .background(RoundedRectangle(cornerRadius: 8).fill(active ? Theme.selb : .clear))
        .overlay(alignment: .leading) {
            if active { RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 3).padding(.vertical, 9) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isBook { open(item.id) } else { withAnimation(.snappy) { model.setCollapsed(item.id, !item.collapsed) } }
        }
        .contextMenu { ItemMenu(item: item) }
    }
}

// MARK: - book pane (sections → pages)

struct BookPane: View {
    @Environment(LibraryModel.self) private var model
    let bookId: String
    let pageId: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let book = model.item(bookId), book.type == .book, !book.deleted {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed.fill").font(.system(size: 20))
                        .foregroundStyle(book.color.flatMap(Color.init(hex:)) ?? Theme.accent)
                    Text(book.title.isEmpty ? "Untitled book" : book.title).font(.system(size: 16, weight: .bold)).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 8)
                HStack(spacing: 8) {
                    Pill("+ Page") { addPage(book) }
                    Pill("+ Section") {
                        if let s = model.add(.section, under: book.id), let p = model.add(.page, under: s.id) { open(p.id) }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 8)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        let sections = model.children(of: book.id)
                        if sections.isEmpty { Tip("No sections yet. Press + Section.") }
                        ForEach(sections) { s in SectionNode(section: s, pageId: pageId, open: open) }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 20)
                }
            } else {
                Text("Pick a book").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.mute)
                    .padding(14)
                Tip("Choose a book in a bag to see its sections and pages here.")
                    .padding(.horizontal, 6)
                Spacer()
            }
        }
    }

    private func addPage(_ book: Item) {
        var section = model.item(pageId).flatMap { $0.parentId }.flatMap { model.item($0) }
        if section?.parentId != book.id { section = model.children(of: book.id).first }
        if section == nil { section = model.add(.section, under: book.id) }
        guard let s = section, let p = model.add(.page, under: s.id) else { return }
        if s.collapsed { model.setCollapsed(s.id, false) }
        open(p.id)
    }
}

private struct SectionNode: View {
    @Environment(LibraryModel.self) private var model
    let section: Item
    let pageId: String
    let open: (String) -> Void

    var body: some View {
        let pages = model.children(of: section.id)
        let tint = section.color.flatMap(Color.init(hex:)) ?? Theme.accent
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(section.collapsed ? 0 : 90))
                    .foregroundStyle(Theme.mute)
                    .frame(width: 18)
                RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 5, height: 24)
                Text(section.title.isEmpty ? "Untitled section" : section.title)
                    .font(.system(size: 14.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(pages.count)").font(.system(size: 12)).foregroundStyle(Theme.mute)
                Menu { ItemMenu(item: section) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 30, height: 30)
                }
            }
            .padding(.leading, 4).padding(.trailing, 4)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { model.setCollapsed(section.id, !section.collapsed) } }
            .contextMenu { ItemMenu(item: section) }

            if !section.collapsed {
                ForEach(pages) { p in
                    let active = p.id == pageId
                    HStack(spacing: 8) {
                        Image(systemName: p.isPDF ? "doc.richtext" : "doc.text")
                            .font(.system(size: 13)).foregroundStyle(Theme.mute).frame(width: 18)
                        Text(p.title.isEmpty ? "Untitled page" : p.title).font(.system(size: 14)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 34).padding(.trailing, 8)
                    .frame(minHeight: 35)
                    .background(RoundedRectangle(cornerRadius: 8).fill(active ? Theme.selb : .clear))
                    .overlay(alignment: .leading) {
                        if active { RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 3).padding(.vertical, 8).padding(.leading, 26) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { open(p.id) }
                    .contextMenu { ItemMenu(item: p) }
                }
            }
        }
    }
}

// MARK: - shared pieces

/// The same menu from ⋯ and from a long press.
struct ItemMenu: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let item: Item

    var body: some View {
        ForEach(LibraryModel.childTypes(of: item.type), id: \.self) { t in
            Button { _ = model.add(t, under: item.id); if item.collapsed { model.setCollapsed(item.id, false) } } label: {
                Label("New \(t.label.lowercased())", systemImage: t.symbol)
            }
        }
        Button { ui.renaming = ShadowItemRef(id: item.id) } label: { Label("Rename", systemImage: "pencil") }
        if item.type != .page {
            Menu {
                Button("No colour") { model.setColor(item.id, nil) }
                ForEach(itemColors, id: \.hex) { c in Button(c.name) { model.setColor(item.id, c.hex) } }
            } label: { Label("Colour", systemImage: "paintpalette") }
        }
        Button { model.shift(item.id, by: -1) } label: { Label("Move up", systemImage: "arrow.up") }
        Button { model.shift(item.id, by: 1) } label: { Label("Move down", systemImage: "arrow.down") }
        if item.type != .bag {
            Button { ui.moving = ShadowItemRef(id: item.id) } label: { Label("Move to…", systemImage: "folder") }
        }
        Divider()
        Button(role: .destructive) { model.delete(item.id) } label: { Label("Delete", systemImage: "trash") }
    }
}

struct Tip: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.mute)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct Pill: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13.5, weight: .medium))
                .padding(.horizontal, 11).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.chip))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.line))
        }
        .buttonStyle(.plain)
    }
}
