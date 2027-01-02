import SwiftUI
import ImageIO
import ShadowCore

/// What the journal's list shows of a day's page: its first words and one of its pictures. Read in the background
/// and kept while there is room.
enum JournalPeek {
    final class Seen {
        let words: String, picture: UIImage?
        init(words: String, picture: UIImage?) { self.words = words; self.picture = picture }
    }
    private static let seen: NSCache<NSString, Seen> = {
        let c = NSCache<NSString, Seen>()
        c.totalCostLimit = 30 << 20
        return c
    }()

    static func cached(_ key: String) -> Seen? { seen.object(forKey: key as NSString) }

    /// The pictures of a page that are photos (templates are drawings), as their bytes.
    static func pictures(_ doc: Doc) -> [(id: String, src: String)] {
        doc.images.compactMap { o in
            guard let id = o["id"]?.string, let src = o["src"]?.string, src.hasPrefix("data:"), !SVGImage.isSVGDataURL(src) else { return nil }
            return (id, src)
        }
    }

    static func small(_ src: String, _ size: Int) -> UIImage? {
        guard let data = PictureCache.dataURL(src), let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// `chosen`: the picture you picked for the list; `turn`: else which one.
    static func load(_ key: String, page: String, library: Library, chosen: String?, turn: Int) async -> Seen {
        if let s = cached(key) { return s }
        let here = library.cachedDoc(page), store = library.store
        let made = await Task.detached(priority: .utility) { () -> Seen in
            guard let doc = here ?? store.loadDoc(id: page) else { return Seen(words: "", picture: nil) }
            var words = ""
            for b in doc.blocks where words.isEmpty {
                words = String(SearchIndex.words(html: b["html"]?.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(160))
            }
            let all = pictures(doc)
            let one = all.first { $0.id == chosen } ?? (all.isEmpty ? nil : all[turn % all.count])
            return Seen(words: words, picture: one.flatMap { small($0.src, 200) })
        }.value
        let px = made.picture.map { Int($0.size.width * $0.size.height * 4) } ?? 0
        seen.setObject(made, forKey: key as NSString, cost: px + 400)
        return made
    }
}

/// The journal's days. A day is an ordinary page: it opens in the page editor, with the pen, pictures and text.
struct LifeJournalView: View {
    @Environment(LibraryModel.self) private var model
    let store: LifeStore
    let open: (String) -> Void
    @State private var choosing = false
    @State private var deleting: Item?
    @State private var picking: Item?

    var body: some View {
        let days = model.journal(), today = LifeDates.today
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("Memories & Journal").font(.system(size: 18, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                LifeIconButton("calendar", "Open a day") { choosing = true }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            Divider().overlay(Theme.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    Button { open(today) } label: {
                        Label(days.contains { $0.id == LifeJournal.page(today) } ? "Open today's entry" : "Write about today", systemImage: "square.and.pencil")
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 46).background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("journalToday")
                    if model.lifeMover.journalLeft > 0 {
                        Label("\(model.lifeMover.journalLeft) older \(model.lifeMover.journalLeft == 1 ? "day is" : "days are") still waiting to come here, with \(model.lifeMover.journalLeft == 1 ? "its" : "their") pictures.",
                              systemImage: "hourglass").font(.system(size: 13)).foregroundStyle(Theme.mute).padding(.top, 4)
                    }
                    if days.isEmpty { Tip("No days yet. Each day gets a page of its own: write, draw and put pictures on it.") }
                    ForEach(Array(days.enumerated()), id: \.element.id) { i, p in
                        let date = LifeJournal.date(p.id) ?? today
                        if i == 0 || LifeDate.month(LifeJournal.date(days[i - 1].id) ?? today) != LifeDate.month(date) {
                            Text(monthTitle(LifeDate.month(date))).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.mute).padding(.top, 10).padding(.leading, 4)
                        }
                        row(p, date, today)
                    }
                }
                .padding(16)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $choosing) { DaySheet(title: "Open a day", date: today) { open($0) } }
        .sheet(item: $picking) { p in ListPictureSheet(page: p) }
        .confirmationDialog("Delete the page of this day?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { p in
            Button("Delete", role: .destructive) { model.delete(p.id) }
        } message: { _ in Text("It stays in the recycle bin, in Settings.") }
    }

    private func row(_ p: Item, _ date: String, _ today: String) -> some View {
        HStack(spacing: 4) {
            Button { open(date) } label: {
                JournalRow(page: p, date: date, turn: store.settings.variedPictures ? LifeDate.number(today) + p.id.unicodeScalars.reduce(0) { $0 + Int($1.value) } : 0)
            }
            .buttonStyle(.plain)
            Menu {
                Button { picking = p } label: { Label("Picture in this list…", systemImage: "photo") }
                Button(role: .destructive) { deleting = p } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.mute).frame(width: 36, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(LifeDates.title(date))")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.pane2))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
    }
}

private struct JournalRow: View {
    @Environment(LibraryModel.self) private var model
    let page: Item
    let date: String
    let turn: Int
    @State private var seen: JournalPeek.Seen?

    var body: some View {
        let chosen = page.raw["thumb"]?.string
        let stamp = model.library?.docStamp(page.id) ?? 0
        let key = "\(page.id)-\(stamp)-\(chosen ?? "")-\(turn)"
        HStack(spacing: 12) {
            if let picture = seen?.picture {
                Image(uiImage: picture).resizable().scaledToFill().frame(width: 60, height: 60).clipShape(RoundedRectangle(cornerRadius: 9)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(LifeDates.title(date)).font(.system(size: 15, weight: .semibold))
                if let w = seen?.words, !w.isEmpty { Text(w).font(.system(size: 13)).foregroundStyle(Theme.mute).lineLimit(2) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .task(id: key) {
            if let library = model.library { seen = await JournalPeek.load(key, page: page.id, library: library, chosen: chosen, turn: turn) }
        }
    }
}

/// Choose which of a day's pictures its row shows.
private struct ListPictureSheet: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let page: Item
    @State private var pictures: [(id: String, image: UIImage)]?

    var body: some View {
        NavigationStack {
            ScrollView {
                if let pictures {
                    if pictures.isEmpty { Tip("There are no pictures on this page.") }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                        ForEach(pictures, id: \.id) { p in
                            let on = page.raw["thumb"]?.string == p.id
                            Button { model.setListPicture(page.id, on ? nil : p.id); dismiss() } label: {
                                Image(uiImage: p.image).resizable().scaledToFit().frame(maxWidth: .infinity, minHeight: 100)
                                    .overlay { if on { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 3) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(on ? "Chosen picture" : "Picture")
                        }
                    }
                    .padding(14)
                } else { ProgressView().padding(40) }
            }
            .navigationTitle("Picture in the list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            guard let doc = model.library?.doc(page.id) else { pictures = []; return }
            pictures = await Task.detached(priority: .userInitiated) {
                JournalPeek.pictures(doc).compactMap { p in JournalPeek.small(p.src, 320).map { (id: p.id, image: $0) } }
            }.value
        }
    }
}

/// Over a day's page: back to the list, and the days before and after it.
struct JournalBar: View {
    @Environment(LibraryModel.self) private var model
    let date: String
    /// the panes are hidden: the button that brings them back
    let showPanes: (() -> Void)?
    let list: () -> Void
    let open: (String) -> Void

    var body: some View {
        let days = model.journal().compactMap { LifeJournal.date($0.id) }
        let before = days.first { $0 < date }, after = days.last { $0 > date }
        HStack(spacing: 2) {
            if let showPanes {
                LifeIconButton("sidebar.left", "Show bags, books and pages", action: showPanes)
            }
            Button(action: list) {
                Label("All days", systemImage: "chevron.left").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 8).frame(height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            LifeIconButton("chevron.left", "Day before") { if let before { open(before) } }.disabled(before == nil).opacity(before == nil ? 0.3 : 1)
            Text(LifeDates.title(date)).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            LifeIconButton("chevron.right", "Day after") { if let after { open(after) } }.disabled(after == nil).opacity(after == nil ? 0.3 : 1)
            Spacer(minLength: 0)
            Button("Today") { open(LifeDates.today) }.font(.system(size: 14, weight: .semibold)).disabled(date == LifeDates.today).padding(.trailing, 8)
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(Theme.rib)
    }
}
