import SwiftUI
import PhotosUI
import ImageIO
import ShadowCore

/// Pictures of the journal, made small in the background and kept while there is room.
enum LifePhotos {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 60 << 20
        return c
    }()

    static func cached(_ id: String, _ size: Int) -> UIImage? { cache.object(forKey: "\(id)-\(size)" as NSString) }

    static func load(_ id: String, url: URL, size: Int) async -> UIImage? {
        if let i = cached(id, size) { return i }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return small(s, size)
        }.value
        if let image { cache.setObject(image, forKey: "\(id)-\(size)" as NSString, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }

    private static func small(_ s: CGImageSource, _ size: Int) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: size]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// A photo as it is kept: upright, at most 2000 dots wide, without its place and camera data.
    static func keep(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return small(s, 2000)?.jpegData(compressionQuality: 0.82)
        }.value
    }
}

struct JournalPhoto: View {
    let store: LifeStore
    let id: String
    let size: Int
    var fill = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? LifePhotos.cached(id, size) {
                if fill { Image(uiImage: image).resizable().scaledToFill() } else { Image(uiImage: image).resizable().scaledToFit() }
            } else {
                Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(Theme.mute)
                    .frame(maxWidth: .infinity, minHeight: fill ? 0 : 120, maxHeight: fill ? .infinity : nil)
                    .background(Theme.chip)
            }
        }
        .task(id: id) { if let url = store.photoURL(id) { image = await LifePhotos.load(id, url: url, size: size) } }
    }
}

struct LifeJournalView: View {
    let store: LifeStore
    @State private var date = LifeDates.today
    @State private var reading = false
    @State private var words = ""
    @State private var choosing = false
    /// changes at each start of the app: the "varied" pictures in the list
    private static let turn = Int.random(in: 0..<1000)

    var body: some View {
        GeometryReader { g in
            if g.size.width >= 620 {
                HStack(spacing: 0) {
                    list(wide: true).frame(width: 250)
                    Divider().overlay(Theme.line)
                    page
                }
            } else if reading {
                VStack(spacing: 0) {
                    HStack { LifeIconButton("chevron.left", "All entries") { reading = false }; Spacer() }
                    page
                }
            } else {
                list(wide: false)
            }
        }
        .onAppear { store.readJournal() }
        .sheet(isPresented: $choosing) { DaySheet(title: "Open a day", date: date) { open($0) } }
    }

    private var page: some View { JournalPage(store: store, entry: store.entry(date)).id(date) }

    private func open(_ d: String) { date = d; reading = true }

    private func list(wide: Bool) -> some View {
        let w = words.trimmingCharacters(in: .whitespaces)
        let found = w.isEmpty ? store.entries : store.entries.filter { $0.title.localizedStandardContains(w) || $0.text.localizedStandardContains(w) || $0.date.contains(w) }
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button("Today") { open(LifeDates.today) }.font(.system(size: 15, weight: .semibold)).padding(.leading, 6)
                Spacer(minLength: 0)
                LifeIconButton("calendar", "Open a day") { choosing = true }
            }
            .padding(.horizontal, 8).padding(.top, 6)
            TextField("Search", text: $words).padding(.horizontal, 10).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 9).fill(Theme.chip)).padding(.horizontal, 10).padding(.bottom, 6)
            Divider().overlay(Theme.line)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if found.isEmpty { Tip(w.isEmpty ? "No entries yet. Write about today." : "Nothing found.") }
                    ForEach(Array(found.enumerated()), id: \.element.date) { i, e in
                        if i == 0 || LifeDate.month(found[i - 1].date) != LifeDate.month(e.date) {
                            Text(monthTitle(LifeDate.month(e.date))).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute).padding(.top, 8).padding(.leading, 6)
                        }
                        row(e, on: wide && e.date == date)
                    }
                }
                .padding(6)
            }
        }
    }

    private func row(_ e: LifeEntry, on: Bool) -> some View {
        Button { open(e.date) } label: {
            HStack(spacing: 10) {
                if let p = e.listPhoto(turn: store.settings.variedThumbnails == true ? Self.turn + LifeDate.number(e.date) : 0) {
                    JournalPhoto(store: store, id: p, size: 160, fill: true).frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 8)).id(p)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(LifeDates.date(e.date).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).font(.system(size: 14, weight: .semibold))
                    Text(e.title.isEmpty ? e.text : e.title).font(.system(size: 13)).lineLimit(2).opacity(0.8)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? Theme.onSel : Theme.ink)
            .padding(6)
            .background(ChosenRow(on: on, radius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One day on a page shaped like A4; it grows when there is more.
private struct JournalPage: View {
    @Environment(\.scenePhase) private var phase
    let store: LifeStore
    @State private var entry: LifeEntry
    /// as last saved or read
    @State private var saved: LifeEntry
    @State private var picks: [PhotosPickerItem] = []
    @State private var adding = false

    init(store: LifeStore, entry: LifeEntry) {
        self.store = store
        _entry = State(initialValue: entry)
        _saved = State(initialValue: entry)
    }

    var body: some View {
        GeometryReader { g in
            let width = min(794, max(200, g.size.width - 24))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(LifeDates.date(entry.date).formatted(.dateTime.weekday(.wide).day().month(.wide).year())).font(.system(size: 14)).foregroundStyle(Theme.mute)
                        Spacer(minLength: 0)
                        links
                        PhotosPicker(selection: $picks, maxSelectionCount: 20, matching: .images) {
                            Image(systemName: "photo.badge.plus").font(.system(size: 18)).frame(width: 40, height: 40)
                        }
                        .disabled(adding)
                        .accessibilityLabel("Add photos")
                    }
                    field("Title", $entry.title).font(.system(size: 24, weight: .semibold))
                    field("Write about the day…", $entry.text).font(.system(size: 17)).lineSpacing(5).accessibilityIdentifier("journalText")
                    if adding { ProgressView() }
                    ForEach(entry.photos, id: \.self) { photo($0) }
                    Spacer(minLength: 0)
                }
                .padding(width * 0.07)
                .frame(width: width, alignment: .topLeading)
                .frame(minHeight: width * 297 / 210, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.pane2))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line))
                .padding(12)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // saved when you stop for a moment, and whenever the page goes away
        .task(id: entry) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Task.isCancelled { save() }
        }
        .onDisappear(perform: save)
        .onChange(of: phase) { _, p in if p != .active { save() } }
        // written on another device while nothing was changed here
        .onChange(of: store.entries) { _, _ in
            let now = store.entry(entry.date)
            if entry == saved {
                if now != saved { entry = now; saved = now }
            } else {
                // photos that came in while you were writing
                entry.photos += now.photos.filter { !saved.photos.contains($0) && !entry.photos.contains($0) }
            }
        }
        .onChange(of: picks) { _, p in if !p.isEmpty { add(p) } }
    }

    private func save() {
        guard entry != saved else { return }
        saved = entry
        store.save(entry)
    }

    /// Arabic starts at the right.
    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        let first = text.wrappedValue.unicodeScalars.first { $0.properties.isAlphabetic }
        let rtl = first.map { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) } ?? false
        return TextField(hint, text: text, axis: .vertical).textFieldStyle(.plain).multilineTextAlignment(.leading)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }

    private var links: some View {
        let events = store.calendar.on(entry.date)
        let event = store.calendar.events.first { $0.id == entry.event }, goal = store.goal(entry.goal)
        return Menu {
            Picker("Event", selection: $entry.event) {
                Text("No event").tag(String?.none)
                ForEach(events) { Text($0.title).tag(String?.some($0.id)) }
                if let event, !events.contains(event) { Text(event.title).tag(String?.some(event.id)) }
            }
            .pickerStyle(.menu)
            Picker("Goal", selection: $entry.goal) {
                Text("No goal").tag(String?.none)
                ForEach(store.goals.goals) { Text($0.title).tag(String?.some($0.id)) }
            }
            .pickerStyle(.menu)
        } label: {
            let names = [event?.title, goal?.title].compactMap { $0 }
            Label(names.isEmpty ? "Link" : names.joined(separator: ", "), systemImage: "link").font(.system(size: 13)).lineLimit(1).frame(height: 40)
        }
    }

    private func photo(_ id: String) -> some View {
        JournalPhoto(store: store, id: id, size: 1400)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button { entry.thumbnail = entry.thumbnail == id ? nil : id } label: {
                        Label(entry.thumbnail == id ? "Not the list picture" : "Use as the list picture", systemImage: "star")
                    }
                    Button { move(id, -1) } label: { Label("Move up", systemImage: "arrow.up") }.disabled(entry.photos.first == id)
                    Button { move(id, 1) } label: { Label("Move down", systemImage: "arrow.down") }.disabled(entry.photos.last == id)
                    Button(role: .destructive) {
                        entry.photos.removeAll { $0 == id }
                        if entry.thumbnail == id { entry.thumbnail = nil }
                    } label: { Label("Take off the page", systemImage: "trash") }
                } label: {
                    Image(systemName: entry.thumbnail == id ? "star.circle.fill" : "ellipsis.circle.fill")
                        .font(.system(size: 26)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.55)).padding(8)
                }
                .accessibilityLabel("Photo options")
            }
    }

    private func move(_ id: String, _ step: Int) {
        guard let i = entry.photos.firstIndex(of: id), entry.photos.indices.contains(i + step) else { return }
        entry.photos.swapAt(i, i + step)
    }

    private func add(_ items: [PhotosPickerItem]) {
        picks = []
        adding = true
        save()
        let day = entry.date
        Task {
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self), let jpeg = await LifePhotos.keep(data), let id = store.addPhoto(jpeg) else { continue }
                // through the store: the page may have been left meanwhile
                var now = store.entry(day)
                now.photos.append(id)
                store.save(now)
            }
            adding = false
        }
    }
}
