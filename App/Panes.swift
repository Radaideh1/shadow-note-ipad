import SwiftUI
import ShadowCore

/// Which side panes are showing, like OneNote: none, only sections and pages, or all three columns.
enum NavState: String {
    case hidden, pages, all
}

/// An item's own colour, else the accent colour.
func itemTint(_ item: Item, head: Bool = false) -> Color { item.color.flatMap(Color.init(hex:)) ?? (head ? Theme.headAccent : Theme.accent) }

// MARK: - column 1: bags (always the same list)

struct BagsColumn: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let bagId: String
    let select: (String) -> Void

    var body: some View {
        VStack(spacing: Skin.gap) {
            HStack(spacing: 10) {
                Image("Cover").resizable().interpolation(.high).scaledToFit().frame(width: 36, height: 36)
                Text("SHIORI").font(.system(size: 17, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).frame(height: 58)
            .skinPanel(.head)
            PartLine()
            VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    let bags = model.children(of: nil)
                    LifeBagRow(on: bagId == LifeBook.bagId) { ui.drag.tap { select(LifeBook.bagId) } }
                    if bags.isEmpty { Tip("No bags yet. Press + Bag below, or connect to your server in Settings.") }
                    ForEach(bags) { bag in
                        let on = bag.id == bagId
                        HStack(spacing: 12) {
                            TintedIcon(icon: .bag, color: itemTint(bag), size: 38)
                            Text(bag.title.isEmpty ? "Untitled bag" : bag.title)
                                .font(.system(size: 16.5, weight: on ? .semibold : .medium))
                                .lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(on ? Theme.onSel : Theme.ink)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 58)
                        .background(ChosenRow(on: on, radius: 11))
                        .contentShape(Rectangle())
                        .onTapGesture { ui.drag.tap { select(bag.id) } }
                        .movable(bag, gap: 3, radius: 11) { if !on, model.item(ui.drag.held ?? "")?.type != .bag { select(bag.id) } }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .dropLine(bag.id)
                    }
                    ListEnd(parent: nil)
                }
                .padding(6)
                .holdsRows()
            }
            .background(alignment: .bottom) { SkinBags() }
            Divider().overlay(Theme.line)
            FooterButton(title: "Bag", label: "New bag") {
                if let b = model.add(.bag, under: nil) { select(b.id) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            }
            .skinPanel(.list)
        }
        .skinGap()
    }
}

/// The built-in bag, always first.
private struct LifeBagRow: View {
    let on: Bool
    let select: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sun.max.fill").font(.system(size: 22)).foregroundStyle(Theme.accent).frame(width: 38, height: 38)
            Text("Life").font(.system(size: 16.5, weight: on ? .semibold : .medium))
            Spacer(minLength: 0)
        }
        .foregroundStyle(on ? Theme.onSel : Theme.ink)
        .padding(.horizontal, 10)
        .frame(minHeight: 58)
        .background(ChosenRow(on: on, radius: 11))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("lifeBag")
    }
}

// MARK: - column 2: groups and books in the chosen bag

struct BooksColumn: View {
    @Environment(LibraryModel.self) private var model
    let bagId: String
    let bookId: String
    let open: (String) -> Void

    var body: some View {
        VStack(spacing: Skin.gap) {
            if let bag = model.item(bagId), bag.type == .bag, !bag.deleted {
                HStack(spacing: 8) {
                    Text(bag.title.isEmpty ? "Untitled bag" : bag.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Menu { ItemMenu(item: bag) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.headAccent).frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Bag options")
                }
                .padding(.leading, 14).padding(.trailing, 6).frame(height: 58)
                .skinPanel(.head)
                PartLine()
                VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        let kids = model.children(of: bag.id)
                        if kids.isEmpty { Tip("This bag is empty. Press + Book below.") }
                        ForEach(kids) { k in BookTreeRow(item: k, depth: 0, bookId: bookId, open: open) }
                        ListEnd(parent: bag.id)
                    }
                    .padding(6)
                    .holdsRows()
                }
                Divider().overlay(Theme.line)
                Menu {
                    Button { if let b = model.add(.book, under: bag.id) { open(b.id) } } label: { Label("New book", systemImage: "book.closed") }
                    Button { _ = model.add(.group, under: bag.id) } label: { Label("New group", systemImage: "folder") }
                } label: {
                    FooterLabel(title: "Book")
                }
                .accessibilityLabel("New book or group")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                }
                .skinPanel(.list)
            } else {
                Spacer()
                Tip("Choose a bag.")
                Spacer()
            }
        }
        .skinGap()
    }
}

private struct BookTreeRow: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let item: Item
    let depth: Int
    let bookId: String
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            row
            if item.type == .group && !model.isClosed(item.id) {
                // an open group: its books in a frame of their own under its card
                VStack(alignment: .leading, spacing: 0) {
                    let kids = model.children(of: item.id)
                    if kids.isEmpty { Tip("Empty group. Drag a book onto it.") }
                    ForEach(kids) { k in AnyView(BookTreeRow(item: k, depth: depth + 1, bookId: bookId, open: open)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
            }
        }
        .padding(.vertical, item.type == .group ? 3 : 0)
        .dropLine(item.id, indent: 4)
    }

    /// Something is held over this row for a moment: a closed group opens, a book shows its sections.
    private func rest() {
        guard let t = model.item(ui.drag.held ?? "")?.type else { return }
        if item.type == .group { if t == .book { model.setCollapsed(item.id, false) } } else if (t == .section || t == .page), item.id != bookId { open(item.id) }
    }

    private var row: some View {
        let isBook = item.type == .book
        let on = isBook && item.id == bookId
        return HStack(spacing: 10) {
            if isBook {
                TintedIcon(icon: .book, color: itemTint(item), size: 26)
            } else {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(itemTint(item))
                    .frame(width: 26)
            }
            Text(item.title.isEmpty ? (isBook ? "Untitled book" : "Untitled group") : item.title)
                .font(.system(size: 15, weight: on || !isBook ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
            if !isBook {
                Image(systemName: model.isClosed(item.id) ? "chevron.down" : "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.mute)
            }
        }
        .foregroundStyle(on ? Theme.onSel : Theme.ink)
        .padding(.leading, isBook ? (depth > 0 ? 14 : 10) : 12)
        .padding(.trailing, 10)
        .frame(minHeight: isBook ? 38 : 40)
        .background {
            if isBook {
                ChosenRow(on: on, radius: 9)
            } else {
                RoundedRectangle(cornerRadius: 10).fill(Theme.chip).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            ui.drag.tap { if isBook { open(item.id) } else { withAnimation(.snappy) { model.setCollapsed(item.id, !model.isClosed(item.id)) } } }
        }
        .movable(item, gap: 2, open: rest)
    }
}

// MARK: - column 3: sections and pages of the open book

struct SectionsColumn: View {
    @Environment(LibraryModel.self) private var model
    let bookId: String
    let pageId: String
    let open: (String) -> Void
    /// shown when this column is alone: opens the bags and books
    let back: (() -> Void)?
    let addSection: () -> Void
    let addPage: () -> Void
    let addPDF: () -> Void
    /// how high the pane is (the scene at its foot needs room)
    var room: CGFloat = 0

    var body: some View {
        VStack(spacing: Skin.gap) {
            HStack(spacing: 8) {
                if let back {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.headAccent).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show bags and books")
                }
                if let book = model.item(bookId), book.type == .book, !book.deleted {
                    TintedIcon(icon: .book, color: itemTint(book, head: true), size: 26)
                    Text(book.title.isEmpty ? "Untitled book" : book.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Menu { ItemMenu(item: book) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.headAccent).frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Book options")
                } else {
                    Text("Pick a book").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.mute)
                    Spacer(minLength: 0)
                }
            }
            .padding(.leading, back == nil ? 14 : 4).padding(.trailing, 6).frame(height: 58)
            .skinPanel(.head)
            PartLine()
            SkinBanner(title: model.item(bookId)?.title ?? "")
            VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let book = model.item(bookId), book.type == .book, !book.deleted {
                        let sections = model.children(of: book.id)
                        if sections.isEmpty { Tip("No sections yet. Press + Section below.") }
                        ForEach(sections) { s in SectionRows(section: s, pageId: pageId, open: open) }
                        ListEnd(parent: book.id)
                    } else {
                        Tip("Choose a book to see its sections and pages here.")
                    }
                }
                .padding(6)
                .holdsRows()
            }
            if Skin.now?.footBelow == false { SkinFoot(room: room).padding(Skin.gap) }
            Divider().overlay(Theme.line)
            HStack(spacing: 2) {
                FooterButton(title: "Section", label: "New section", action: addSection)
                FooterButton(title: "Page", label: "New page", action: addPage)
                FooterButton(title: "PDF", label: "New PDF page", action: addPDF)
                if !Skin.on { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 6)
            .disabled(model.item(bookId) == nil)
            }
            .skinPanel(.list)
            if Skin.now?.footBelow == true { SkinFoot(room: room) }
        }
        .skinGap()
    }
}

private struct SectionRows: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let section: Item
    let pageId: String
    let open: (String) -> Void

    var body: some View {
        let pages = model.children(of: section.id)
        let color = itemTint(section)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(model.isClosed(section.id) ? 0 : 90))
                    .foregroundStyle(Theme.mute)
                    .frame(width: 12)
                TintedIcon(icon: .section, color: color, size: 24)
                Text(section.title.isEmpty ? "Untitled section" : section.title)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(pages.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.mute)
                Menu { ItemMenu(item: section) } label: {
                    Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 30, height: 34)
                }
            }
            .padding(.leading, 6).padding(.trailing, 2)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { ui.drag.tap { withAnimation(.snappy) { model.setCollapsed(section.id, !model.isClosed(section.id)) } } }
            .movable(section, gap: 1, radius: 9) {
                if model.item(ui.drag.held ?? "")?.type == .page { model.setCollapsed(section.id, false) }
            }

            if !model.isClosed(section.id) {
                ForEach(pages) { p in
                    let on = p.id == pageId
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title.isEmpty ? "Untitled page" : p.title)
                                .font(.system(size: 14.5, weight: on ? .semibold : .regular)).lineLimit(1)
                                .foregroundStyle(on ? Theme.onSel : Theme.ink)
                            Text(subtitle(p)).font(.system(size: 12)).foregroundStyle(on && Skin.now?.chosenInk != nil ? Theme.onSel.opacity(0.8) : Theme.mute).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if p.isPDF {
                            Image(systemName: "doc.richtext").font(.system(size: 14)).foregroundStyle(Theme.mute)
                        }
                    }
                    .padding(.leading, 40).padding(.trailing, 10)
                    .frame(minHeight: 50)
                    .background(ChosenRow(on: on, radius: 9))
                    .overlay(alignment: .leading) {
                        if on { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3).padding(.vertical, 10).padding(.leading, 30) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { ui.drag.tap { open(p.id) } }
                    .movable(p, gap: 1, radius: 9)
                    .dropLine(p.id, indent: 30)
                }
            }
        }
        .dropLine(section.id)
    }

    private func subtitle(_ p: Item) -> String {
        let date = p.updatedAt > 0 ? Date(timeIntervalSince1970: p.updatedAt / 1000).formatted(date: .abbreviated, time: .omitted) : ""
        return p.isPDF ? (date.isEmpty ? "PDF" : "PDF · " + date) : date
    }
}

// MARK: - footer buttons ("+ Page")

struct FooterLabel: View {
    let title: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 16, weight: .medium))
            Text(title).font(.system(size: 16, weight: .medium))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .foregroundStyle(Theme.accent)
        .padding(.horizontal, Skin.on ? 5 : 8)
        .frame(maxWidth: Skin.on ? .infinity : nil)
        .frame(height: Skin.on ? 40 : 52)
        .background { if Skin.on { RoundedRectangle(cornerRadius: 8).fill(Theme.bg.opacity(0.45)).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.2) } }
        .padding(.vertical, Skin.on ? 7 : 0)
        .contentShape(Rectangle())
    }
}

struct FooterButton: View {
    let title: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { FooterLabel(title: title) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

// MARK: - shared pieces

/// The same menu from ⋯ and from holding a row.
struct ItemMenu: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let item: Item

    /// In a row's own menu: that closes first (a sheet or a question can't open over it).
    private func run(_ f: @escaping () -> Void) {
        guard ui.drag.menu != nil else { f(); return }
        ui.drag.menu = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: f)
    }

    var body: some View {
        ForEach(LibraryModel.childTypes(of: item.type), id: \.self) { t in
            Button { run { _ = model.add(t, under: item.id); if model.isClosed(item.id) { model.setCollapsed(item.id, false) } } } label: {
                Label("New \(t.label.lowercased())", systemImage: t.symbol)
            }
        }
        if item.type == .page {
            Button { run { ui.sideRequest = item.id } } label: { Label("Open on the right", systemImage: "rectangle.split.2x1") }
        }
        Button { run { ui.renaming = ShadowItemRef(id: item.id) } } label: { Label("Rename", systemImage: "pencil") }
        if item.type != .page {
            Menu {
                Button("No colour") { run { model.setColor(item.id, nil) } }
                ForEach(itemColors, id: \.hex) { c in Button(c.name) { run { model.setColor(item.id, c.hex) } } }
            } label: { Label("Colour", systemImage: "paintpalette") }
        }
        Button { run { model.shift(item.id, by: -1) } } label: { Label("Move up", systemImage: "arrow.up") }
        Button { run { model.shift(item.id, by: 1) } } label: { Label("Move down", systemImage: "arrow.down") }
        if item.type != .bag {
            Button { run { ui.moving = ShadowItemRef(id: item.id) } } label: { Label("Move to…", systemImage: "folder") }
        }
        Divider()
        Button(role: .destructive) { run { model.delete(item.id) } } label: { Label("Delete", systemImage: "trash") }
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

// MARK: - split view pieces

/// One page, or two with a bar between them to make one side wider.
///
/// Giving a page another width is slow (its ink, paper and frame are drawn again), so it does not happen while the
/// bar moves: when you take hold of the bar both pages get, once, the most room they could need; the right page and
/// the bar then only slide over the left one, which looks the same. Letting go gives them their real widths.
struct SplitPages<Left: View, Right: View>: View {
    @Binding var fraction: Double
    let total: CGFloat
    let on: Bool
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @State private var slide = SplitSlide()
    @GestureState private var held = false

    private static var bar: CGFloat { 14 }

    var body: some View {
        let width = MainView.rightWidth(fraction, total: total)
        ZStack(alignment: .topLeading) {
            left.frame(width: on ? max(0, total - (slide.on ? MainView.rightWidth(0, total: total) : width) - Self.bar) : total)
            if on {
                right.frame(width: slide.on ? MainView.rightWidth(1, total: total) : width)
                    .background(Theme.bg)
                    .modifier(Slid(slide: slide, rest: total - width))
                    .transition(.move(edge: .trailing))
                divider
                    .modifier(Slid(slide: slide, rest: total - width - Self.bar, before: Self.bar))
                    .transition(.move(edge: .trailing))
            }
        }
        // (the system can also break the drag off: then `held` goes back by itself too)
        .onChange(of: held) { _, h in if !h { finish() } }
    }

    private var divider: some View {
        ZStack {
            Rectangle().fill(Theme.line).frame(width: 1)
            Capsule().fill(slide.on ? Theme.accent : Theme.mute.opacity(0.6)).frame(width: 5, height: 52)
        }
        .frame(width: Self.bar)
        .frame(maxHeight: .infinity)
        .background(Theme.rib)
        .contentShape(Rectangle())
        // measured on the screen: measured on the bar itself, which moves along, the bar would jump back and forth
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($held) { _, h, _ in h = true }
            .onChanged { v in
                if !slide.on {
                    slide.from = MainView.rightWidth(fraction, total: total)
                    slide.x = total - slide.from
                    slide.on = true
                }
                let x = (total - MainView.rightWidth(Double((slide.from - v.translation.width) / max(total, 1)), total: total)).rounded()
                if x != slide.x { slide.x = x }
            })
        .accessibilityElement()
        .accessibilityLabel("Resize the two pages")
        .accessibilityIdentifier("splitBar")
    }

    private func finish() {
        guard slide.on else { return }
        if slide.x != total - slide.from { fraction = Double((total - slide.x) / max(total, 1)) }
        slide.on = false
    }
}

/// Where the right page's left edge is while the bar is held. Only `Slid` reads `x`, so a move redraws nothing else.
@Observable
final class SplitSlide {
    var on = false
    var x: CGFloat = 0
    @ObservationIgnored var from: CGFloat = 0
}

private struct Slid: ViewModifier {
    let slide: SplitSlide
    let rest: CGFloat
    var before: CGFloat = 0
    func body(content: Content) -> some View { content.offset(x: slide.on ? slide.x - before : rest) }
}

/// Choose the page to open on the right.
struct SidePagePicker: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let bookId: String
    let exclude: String
    let pick: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.children(of: bookId).filter { $0.type == .section }) { s in
                    Section(s.title.isEmpty ? "Untitled section" : s.title) {
                        ForEach(model.children(of: s.id).filter { $0.type == .page && $0.id != exclude }) { p in
                            Button { pick(p.id) } label: {
                                Label(p.title.isEmpty ? "Untitled page" : p.title, systemImage: p.isPDF ? "doc.richtext" : "doc.text")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Open on the right")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
