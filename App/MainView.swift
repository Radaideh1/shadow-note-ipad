import SwiftUI
import UniformTypeIdentifiers
import ShadowCore

/// The whole app: Bags pane, book pane (sections and pages), top bar, ribbon and the page.
struct MainView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var editor = Editor()
    @State private var ui = AppUI()
    @AppStorage("ui.book") private var bookId = ""
    @AppStorage("ui.page") private var pageId = ""
    @AppStorage("ui.tab") private var tab = "draw"
    @AppStorage("ui.nav") private var navRaw = NavState.all.rawValue
    @AppStorage("ui.bag") private var bagId = ""
    @AppStorage("ui.lifeBook") private var lifeBookRaw = LifeBook.dashboard.rawValue
    @State private var life = LifeStore()
    /// the journal's page open in the Life bag ("" = the list of days)
    @AppStorage("ui.lifePage") private var lifePageId = ""
    /// the page open on the right in split view ("" = no split)
    @AppStorage("ui.side") private var sidePageId = ""
    /// how much of the width the right page takes
    @AppStorage("ui.splitFraction") private var splitFraction = 0.46
    /// the tab to go back to when the cursor leaves the table
    @State private var tabBefore = "home"
    @State private var pickingSide = false
    @State private var newTitle = ""
    @State private var pickingPDF = false
    @State private var pdfIntoPage = false
    @State private var readingPDF = false
    @State private var exporting = false

    // (in three parts: as one it is too long for the compiler)
    var body: some View {
        withSheets
        .alert("Rename", isPresented: Binding(get: { ui.renaming != nil }, set: { if !$0 { ui.renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Save") { if let r = ui.renaming { model.rename(r.id, to: newTitle) }; ui.renaming = nil }
            Button("Cancel", role: .cancel) { ui.renaming = nil }
        }
        .onChange(of: ui.renaming) { _, r in newTitle = r.flatMap { model.item($0.id)?.title } ?? "" }
        .fileImporter(isPresented: $pickingPDF, allowedContentTypes: [.pdf], allowsMultipleSelection: !pdfIntoPage) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            if pdfIntoPage { putPDFInPage(urls[0]) } else { newPDFPages(urls) }
        }
        .onOpenURL { url in
            // a PDF shared or opened from another app becomes a new page
            if url.pathExtension.lowercased() == "pdf" || url.isFileURL { newPDFPages([url]) }
        }
        .overlay(alignment: .top) {
            if readingPDF {
                Label("Reading the PDF…", systemImage: "doc.richtext")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Theme.pane2))
                    .overlay(Capsule().stroke(Theme.line))
                    .padding(.top, 60)
                    .transition(.opacity)
                    .accessibilityIdentifier("readingPDF")
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }

    /// the panes and the page
    private var layout: some View {
        GeometryReader { geo in
            // the panes push the page aside when there is room for both, otherwise they open over it
            let narrow = isLife && openPage == nil ? Self.lifeOverlays(nav, width: geo.size.width) : Self.overlays(nav, width: geo.size.width + (isLife && nav == .all ? 273 : 0)) // (the Life bag has one column less)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if !narrow && nav != .hidden { columns(narrow: false, size: geo.size).transition(.move(edge: .leading)) }
                    main(narrow: narrow)
                }
                if narrow && nav != .hidden {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { setNav(.hidden) }
                    columns(narrow: true, size: geo.size)
                        .shadow(color: .black.opacity(0.5), radius: 20)
                        .transition(.move(edge: .leading))
                }
            }
        }
        .overlay { DragLayer() }
        .overlay(alignment: .bottom) { NoticeView(text: editor.notice) { editor.notice = nil } }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .environment(ui)
        .environment(editor)
    }

    private var watching: some View {
        layout
        .onAppear {
            chooseStart()
            editor.linkLabel = { id in
                let title = model.item(id)?.title ?? ""
                return title.isEmpty ? "Untitled page" : title
            }
            editor.openLink = { page, _ in goToPage(page) }
            if tab == "table" { tab = "home" }
            DirectionKeys.shared.turn = { [editor] rtl in editor.setDirection(rtl: rtl) }
            DirectionKeys.shared.start()
        }
        // the Table tab is there while the cursor is in a table
        .onChange(of: tab) { old, new in if new == "table", old != "table" { tabBefore = old } }
        .onChange(of: editor.text.table == nil) { _, out in if out, tab == "table" { withAnimation(.snappy(duration: 0.2)) { tab = tabBefore } } }
        .onChange(of: editor.tableMade) { _, _ in if editor.text.table != nil { withAnimation(.snappy(duration: 0.2)) { tab = "table" } } }
        .sheet(item: $editor.equation) { e in EquationSheet(edit: e) { editor.putEquation($0) } }
        .onChange(of: bookId) { _, id in if !id.isEmpty { UserDefaults.standard.set(id, forKey: "ui.bookFor." + currentBag) } }
        .onChange(of: pageId, initial: true) { _, id in rememberPage(id) }
        .onChange(of: model.revision) { _, _ in if model.item(bookId) == nil || model.item(bookId)?.deleted == true { chooseStart() } }
        .onChange(of: model.revision) { _, _ in if isLife { life.reload() } }
        .onChange(of: phase) { _, p in
            if p == .active { model.wake(); if isLife { life.reload() } }
            // pages are saved as the app leaves the screen: send them before iOS pauses the app
            if p == .background { DispatchQueue.main.async { model.pushBeforeSleep() } }
        }
        .onChange(of: model.notice) { _, n in if let n { editor.notice = n; model.notice = nil } }
    }

    /// For the tests (`-uitest-churn`): opens, swaps and closes pages side by side and highlights, fast and for long.
    private func churn() async {
        guard ProcessInfo.processInfo.arguments.contains("-uitest-churn"), let lib = model.library else { return }
        func rest(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
        await rest(5000)
        let pages = lib.items.values.filter { $0.type == .page && !$0.deleted }.sorted { $0.title < $1.title }.map(\.id)
        guard pages.count > 3 else { return }
        func right(_ i: Int) { let id = pages[i % pages.count]; if id != pageId { sidePageId = id } }
        pageId = pages[0]; right(1)
        await rest(3000)
        Perf.note("churn: memory before", ms: Double(Load.memoryMB))
        for i in 0..<160 {
            switch i % 8 {
            case 0: pageId = pages[(i / 8) % pages.count]
            case 1, 3, 4: right(i * 3 + 1)
            case 2, 6: swapSides()
            case 5: editor.openHosts.forEach { $0.benchHighlight(i); $0.undo() }
            default: if i % 16 == 7 { sidePageId = "" } else { right(i + 2) }
            }
            await rest([40, 90, 160, 260, 420][i % 5])
            if i % 8 == 7 { editor.openHosts.first?.undo() }
        }
        Perf.note("churn: memory after pages", ms: Double(Load.memoryMB))
        pageId = pages[0]; right(1)
        await rest(2500)
        for i in 0..<220 {
            editor.openHosts.forEach { $0.benchHighlight(i) }
            await rest([15, 35, 60, 120][i % 4])
            if i % 25 == 24 { editor.openHosts.forEach { $0.undo(); $0.undo(); $0.redo() } }
        }
        Perf.note("churn: memory after highlights", ms: Double(Load.memoryMB))
        for i in 0..<60 {
            editor.openHosts.forEach { $0.benchHighlight(i) }
            await rest(30)
            if i % 2 == 0 { right(i) } else { swapSides() }
            await rest([50, 130, 300][i % 3])
        }
        await rest(6000)
        Perf.note("churn: memory at the end", ms: Double(Load.memoryMB))
        Perf.note("churn: page views alive", ms: Double(PageCanvasHost.alive))
        Perf.count("churn: done")
    }

    private var withSheets: some View {
        watching
        .task { await churn() }
        .sheet(isPresented: $ui.showSettings) { SettingsView().environment(editor) }
        .sheet(isPresented: $ui.showBin) { RecycleBinView() }
        .sheet(isPresented: $ui.showSearch) { SearchView { h in ui.showSearch = false; openFound(h) } }
        .sheet(isPresented: $exporting) {
            let t = openPage?.title ?? ""
            // a sheet does not get the views' environment by itself
            ExportSheet(title: t.isEmpty ? "Untitled page" : t).environment(editor)
        }
        .sheet(item: $ui.moving) { ref in if let it = model.item(ref.id) { MoveView(item: it) } }
        .sheet(isPresented: $pickingSide) {
            SidePagePicker(bookId: bookId, exclude: pageId) { id in pickingSide = false; openOnRight(id) }
        }
        .onChange(of: ui.sideRequest) { _, id in
            guard let id else { return }
            ui.sideRequest = nil
            openOnRight(id)
        }
    }

    // MARK: side panes

    private var nav: NavState { NavState(rawValue: navRaw) ?? .all }

    private func setNav(_ n: NavState) { withAnimation(.snappy(duration: 0.28)) { navRaw = n.rawValue } }

    /// The chosen bag: the one picked, else the one holding the open book, else the first.
    private var currentBag: String {
        if isLife { return LifeBook.bagId }
        if let b = model.item(bagId), b.type == .bag, !b.deleted { return bagId }
        var id: String? = bookId
        while let i = model.item(id) { if i.type == .bag { return i.id }; id = i.parentId }
        return model.children(of: nil).first?.id ?? ""
    }

    private func isInside(_ id: String, _ ancestor: String) -> Bool {
        var cur: String? = id
        while let i = model.item(cur) { if i.id == ancestor { return true }; cur = i.parentId }
        return false
    }

    private func firstBook(in id: String) -> String? {
        for k in model.children(of: id) {
            if k.type == .book { return k.id }
            if let b = firstBook(in: k.id) { return b }
        }
        return nil
    }

    private var isLife: Bool { bagId == LifeBook.bagId }
    private var lifeBook: LifeBook { LifeBook(rawValue: lifeBookRaw) ?? .dashboard }

    private func openLife(_ book: LifeBook) {
        if openPage != nil { editor.saveOpenPages() }
        editor.reading = false
        lifeBookRaw = book.rawValue
        // (the journal's book opens with its list)
        lifePageId = ""
    }

    /// The journal's page of a day, in the page editor; made if it is not there.
    private func openDay(_ date: String) {
        let page = LifeJournal.page(date)
        if model.item(page).map({ $0.deleted }) ?? true {
            guard !life.readOnly else {
                editor.notice = "Your Life records are being fetched. New days can be written once the server was reached."
                return
            }
            guard model.openJournal(date) != nil else { return }
        }
        showDay(page)
    }

    private func showDay(_ page: String) {
        editor.saveOpenPages()
        life.load(model)
        bagId = LifeBook.bagId
        lifeBookRaw = LifeBook.memories.rawValue
        lifePageId = page
        // (a page needs more room than the other books)
        if nav != .hidden { setNav(.hidden) }
    }

    /// Picking a bag shows its books; the book you had open in it last comes back.
    private func selectBag(_ id: String) {
        if id == LifeBook.bagId {
            guard ui.drag.held == nil else { return }
            editor.saveOpenPages()
            editor.reading = false
            life.load(model)
            bagId = id
            return
        }
        bagId = id
        if isInside(bookId, id) { openPage(of: bookId); return }
        let last = UserDefaults.standard.string(forKey: "ui.bookFor." + id) ?? ""
        if let b = model.item(last), b.type == .book, !b.deleted, isInside(last, id) { openBook(last) }
        else { openBook(firstBook(in: id) ?? "") }
    }

    private func openBook(_ id: String) {
        bookId = id
        if !id.isEmpty { UserDefaults.standard.set(id, forKey: "ui.bookFor." + currentBag) }
        openPage(of: id)
    }

    /// The page goes with the book: the one you had open in it last, else its first (none in an empty book).
    private func openPage(of book: String) {
        // (something held over a book or a bag only opens the list, to be dropped there)
        guard ui.drag.held == nil, book.isEmpty || !isInside(pageId, book) else { return }
        let last = UserDefaults.standard.string(forKey: "ui.pageFor." + book) ?? ""
        if !book.isEmpty, let p = model.item(last), p.type == .page, !p.deleted, isInside(last, book) { pageId = last; return }
        var first = ""
        if !book.isEmpty {
            for s in model.children(of: book) where first.isEmpty {
                first = model.children(of: s.id).first(where: { $0.type == .page })?.id ?? ""
            }
        }
        pageId = first
    }

    private func rememberPage(_ id: String) {
        var cur = model.item(id)?.parentId
        while let c = cur, let it = model.item(c) {
            if it.type == .book { UserDefaults.standard.set(id, forKey: "ui.pageFor." + c); return }
            cur = it.parentId
        }
    }

    static let columnsWidth: CGFloat = 236 + 246 + 276 + 3
    static let pagesWidth: CGFloat = 277
    /// room the page needs next to the panes (the Draw ribbon fits)
    static let pageRoom: CGFloat = 740

    static func overlays(_ nav: NavState, width: CGFloat) -> Bool {
        switch nav {
        case .hidden: return false
        case .pages: return width - pagesWidth < pageRoom
        case .all: return width - columnsWidth < pageRoom
        }
    }

    /// The Life bag has one column less, and its books need less room than a page with its ribbon.
    static func lifeOverlays(_ nav: NavState, width: CGFloat) -> Bool {
        switch nav {
        case .hidden: return false
        case .pages: return width - 259 < 480
        case .all: return width - 486 < 640
        }
    }

    private func columns(narrow: Bool, size: CGSize) -> some View {
        HStack(spacing: 0) {
            if nav == .all {
                BagsColumn(bagId: currentBag, select: selectBag)
                    .frame(width: 226)
                    .fontDesign(Skin.now?.washi == true ? .serif : nil)
                    .background(PaneBack(color: Theme.pane, side: true))
                Divider().overlay(Theme.line)
                if !isLife {
                    BooksColumn(bagId: currentBag, bookId: bookId, open: openBook)
                        .frame(width: 258)
                        .fontDesign(Skin.now?.washi == true ? .serif : nil)
                        .background(PaneBack(color: Theme.pane2, side: true))
                    Divider().overlay(Theme.line)
                }
            }
            if isLife {
                LifeBooksColumn(store: life, selected: lifeBook,
                                open: { book in openLife(book); if narrow { setNav(.hidden) } },
                                back: nav == .pages ? { setNav(.all) } : nil)
                    .frame(width: 258)
                    .fontDesign(Skin.now?.washi == true ? .serif : nil)
                    .background(PaneBack(color: Theme.pane2, side: true))
            } else {
            SectionsColumn(bookId: bookId, pageId: pageId,
                           open: { id in
                               pageId = id
                               // over the page: step aside so you can write (keep the pages beside it if they fit)
                               if narrow { setNav(Self.overlays(.pages, width: size.width) ? .hidden : .pages) }
                           },
                           back: nav == .pages ? { setNav(.all) } : nil,
                           addSection: addSection, addPage: addPage,
                           addPDF: { pdfIntoPage = false; pickingPDF = true },
                           room: size.height)
                .frame(width: 276)
                .fontDesign(Skin.now?.washi == true ? .serif : nil)
                .background(PaneBack(color: nav == .all ? Theme.rib : Theme.pane2, side: true))
            }
            Divider().overlay(Theme.line)
        }
    }

    // MARK: main column

    private func main(narrow: Bool) -> some View {
        VStack(spacing: 0) {
            TopBar(tab: $tab, book: model.item(bookId), nav: nav, canExport: openPage != nil,
                   toggleNav: { setNav(nav == .hidden ? .pages : .hidden) },
                   openAll: { setNav(nav == .all ? .hidden : .all) },
                   export: { exporting = true },
                   life: isLife, tools: !isLife || openPage != nil)
            if !editor.reading && (!isLife || openPage != nil) {
                Ribbon(tab: tab, pageOpen: openPage != nil, addPage: addPage, addSection: addSection,
                       pickPDF: { into in pdfIntoPage = into; pickingPDF = true },
                       splitOn: sidePage != nil, toggleSplit: toggleSplit)
            }
            Divider().overlay(Theme.line)
            Group {
                if isLife, let page = openPage {
                    journalDay(page)
                } else if isLife {
                    LifeView(store: life, book: lifeBook, open: openLife, openDay: openDay)
                        // room for the button that brings the panes back
                        .padding(.leading, nav == .hidden ? 52 : 0)
                        .onAppear { life.load(model) }
                } else if let page = openPage {
                    GeometryReader { g in
                        SplitPages(fraction: $splitFraction, total: g.size.width, on: sidePage != nil) {
                            // a new look rebuilds the page (paper and ink colours)
                            PageScreen(page: page, side: 0, split: sidePage != nil)
                                .id(page.id + ThemeStore.shared.mode.rawValue)
                        } right: {
                            if let right = sidePage {
                                PageScreen(page: right, side: 1, split: true,
                                           onClose: { withAnimation(.snappy) { sidePageId = "" } },
                                           onSwap: swapSides,
                                           // (the page that is on the left already: they change places)
                                           onPick: { id in if id == pageId { swapSides() } else { sidePageId = id } },
                                           onPickElsewhere: { pickingSide = true })
                                    .id(right.id + "-right-" + ThemeStore.shared.mode.rawValue)
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(model.item(bookId) == nil ? "Pick a book" : "Choose a page",
                                           systemImage: "doc.text",
                                           description: Text("Your notes are saved as files on this iPad: \(model.folderDescription)."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.bg)
                }
            }
            .overlay(alignment: .topLeading) {
                if nav == .hidden && !(isLife && openPage != nil && !editor.reading) {
                    // like OneNote: opens bags, books, sections and pages
                    Button { setNav(.all) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.pane2.opacity(0.95)))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                    }
                    .buttonStyle(.plain)
                    .padding(Skin.on ? 20 : 10)
                    .accessibilityLabel("Show bags, books and pages")
                    .transition(.opacity)
                }
            }
        }
    }

    /// A day of the journal: an ordinary page under a bar with the days.
    private func journalDay(_ page: Item) -> some View {
        VStack(spacing: 0) {
            if !editor.reading {
                JournalBar(date: LifeJournal.date(page.id) ?? LifeDates.today, showPanes: nav == .hidden ? { setNav(.all) } : nil,
                           list: { openLife(.memories) }, open: openDay)
                Divider().overlay(Theme.line)
            }
            PageScreen(page: page).id(page.id + ThemeStore.shared.mode.rawValue)
        }
        .onAppear { life.load(model) }
    }

    /// The page open on the right (not the same as the left one).
    private var sidePage: Item? {
        guard !isLife, let p = model.item(sidePageId), p.type == .page, !p.deleted, p.id != pageId else { return nil }
        return p
    }

    static func rightWidth(_ fraction: Double, total: CGFloat) -> CGFloat {
        max(280, min(total - 360, total * fraction))
    }

    /// Split view on or off. On: the next page of the section (or the one before), else choose one.
    private func toggleSplit() {
        if isLife { editor.notice = "Two pages side by side are for your notes. The journal shows one day."; return }
        if sidePage != nil { withAnimation(.snappy) { sidePageId = "" }; return }
        guard let page = openPage else { return }
        let siblings = model.children(of: page.parentId).filter { $0.type == .page }
        let i = siblings.firstIndex(where: { $0.id == page.id }) ?? 0
        if let next = siblings.indices.contains(i + 1) ? siblings[i + 1] : (i > 0 ? siblings[i - 1] : nil) {
            openOnRight(next.id)
        } else {
            pickingSide = true
        }
    }

    private func openOnRight(_ id: String) {
        guard !isLife, id != pageId else { return }
        if openPage == nil { pageId = id; return }
        // make room: the bags and books step aside, sections and pages can stay
        if nav == .all { setNav(.pages) }
        withAnimation(.snappy) { sidePageId = id }
    }

    private func swapSides() {
        guard let right = sidePage else { return }
        let left = pageId
        pageId = right.id
        sidePageId = left
    }

    /// Open a page from a link: its bag and book too.
    private func goToPage(_ id: String) {
        guard let p = model.item(id), p.type == .page, !p.deleted else {
            editor.notice = "That page is not here — it was deleted, or it has not synced yet"
            return
        }
        var book: String?, bag: String?
        var cur = p.parentId
        while let c = cur, let it = model.item(c) {
            if it.type == .book, book == nil { book = it.id }
            if it.type == .bag { bag = it.id }
            cur = it.parentId
        }
        if bag == LifeJournal.bag { showDay(id); return }
        if let bag { bagId = bag }
        if let book { bookId = book }
        pageId = id
    }

    /// A search result: its page, at the box with the words; a book or a section at its first page.
    private func openFound(_ h: SearchIndex.Hit) {
        guard let it = model.item(h.item) else { return }
        func open(_ page: String) {
            if let s = model.item(page)?.parentId { model.setCollapsed(s, false) }
            // the page may be the one on the right already
            if page != sidePageId || sidePage == nil { goToPage(page) }
            editor.goToGoal()
        }
        switch it.type {
        case .page?:
            PageCanvasHost.goal = h.block.map { (page: it.id, block: $0) }
            open(it.id)
        case .section?:
            if let p = model.children(of: it.id).first { open(p.id) } else { showBook(of: it.id) }
        default:
            showBook(of: it.id)
        }
    }

    private func showBook(of id: String) {
        if isInside(id, LifeJournal.bag) {
            selectBag(LifeBook.bagId)
            openLife(.memories)
            if nav == .hidden { setNav(.pages) }
            return
        }
        var cur: String? = id
        while let c = cur, let it = model.item(c) {
            if it.type == .book { bookId = it.id }
            if it.type == .bag { bagId = it.id }
            cur = it.parentId
        }
        if nav == .hidden { setNav(.pages) }
    }

    private var openPage: Item? {
        // in the Life bag: a day of the journal
        if isLife && lifeBook != .memories { return nil }
        guard let p = model.item(isLife ? lifePageId : pageId), p.type == .page, !p.deleted else { return nil }
        return p
    }

    // MARK: actions

    /// Open the last book (or the first one) when the app starts or the book disappears.
    private func chooseStart() {
        if let b = model.item(bookId), b.type == .book, !b.deleted { return }
        bookId = model.firstBook()?.id ?? ""
    }

    /// The section of the open page, else the book's first section (made if there is none).
    private func currentSection() -> Item? {
        guard let book = model.item(bookId) else { return nil }
        var section = model.item(pageId).flatMap { $0.parentId }.flatMap { model.item($0) }
        if section?.parentId != book.id { section = model.children(of: book.id).first }
        if section == nil { section = model.add(.section, under: book.id) }
        return section
    }

    private func newPDFPages(_ urls: [URL]) {
        if isLife { lifePageId = ""; bagId = "" }
        if model.item(bookId) == nil { bookId = model.firstBook()?.id ?? "" }
        guard let s = currentSection() else { model.problem = "Make a book first, then add the PDF to it."; return }
        withAnimation { readingPDF = true }
        Task {
            defer { withAnimation { readingPDF = false } }
            for url in urls {
                do {
                    let page = try await model.importPDFPage(url, into: s.id)
                    pageId = page.id
                } catch {
                    model.problem = "\(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
    }

    private func putPDFInPage(_ url: URL) {
        withAnimation { readingPDF = true }
        Task {
            defer { withAnimation { readingPDF = false } }
            do {
                let f = try await model.storePDF(url)
                editor.insertPDF(fileId: f.id, name: f.name, pages: f.pages)
            } catch {
                model.problem = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func addPage() {
        if isLife { openDay(LifeDates.today); return }
        guard let s = currentSection(), let page = model.add(.page, under: s.id) else { return }
        if model.isClosed(s.id) { model.setCollapsed(s.id, false) }
        pageId = page.id
    }

    private func addSection() {
        if isLife { editor.notice = "The journal makes its years by itself."; return }
        guard model.item(bookId) != nil, let s = model.add(.section, under: bookId) else { return }
        if let page = model.add(.page, under: s.id) { pageId = page.id }
    }
}

// MARK: - top bar

/// Like OneNote: the book on the left, the tabs in the middle, share, settings and the pane button on the right.
private struct TopBar: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    @Environment(AppUI.self) private var ui
    @Binding var tab: String
    let book: Item?
    let nav: NavState
    let canExport: Bool
    let toggleNav: () -> Void
    let openAll: () -> Void
    let export: () -> Void
    var life = false
    /// a page is or can be open (in the Life bag only a day of the journal is one)
    var tools = true

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(["home", "insert", "draw", "view"] + (editor.text.table == nil ? [] : ["table"]), id: \.self) { t in
                Button { withAnimation(.snappy(duration: 0.2)) { tab = t } } label: {
                    Text(t.capitalized)
                        .font(.system(size: 15, weight: tab == t ? .semibold : .regular))
                        .foregroundStyle(tab == t ? Theme.onTab : Theme.offTab)
                        .padding(.horizontal, Skin.on ? 14 : 17).frame(height: 36)
                        .background { TabBack(on: tab == t) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(3)
        .background { TabsBack() }
    }

    var body: some View {
        ZStack {
            HStack(spacing: 2) {
                Button(action: openAll) {
                    HStack(spacing: 9) {
                        if life { Image(systemName: "sun.max.fill").font(.system(size: 20)).foregroundStyle(Theme.headAccent) }
                        else if let book { TintedIcon(icon: .book, color: itemTint(book, head: true), size: 26) }
                        else { Image("Cover").resizable().scaledToFit().frame(width: 26, height: 26) }
                        Text(life ? "Life" : book.map { $0.title.isEmpty ? "Untitled book" : $0.title } ?? "SHIORI")
                            .font(.system(size: 16, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: Skin.on ? nil : 220, alignment: .leading)
                    }
                    .padding(.horizontal, 10).frame(height: 42)
                    .skinPanel(.chip)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Books")
                Spacer(minLength: 6)
                // framed parts stand side by side: a long book name gets shorter instead of going under the tabs
                if Skin.on && !editor.reading && tools {
                    tabs.fixedSize().layoutPriority(1)
                    Spacer(minLength: 6)
                }
                HStack(spacing: Skin.on ? 0 : 2) {
                SyncDot()
                bar("magnifyingglass", "Search") { search() }
                    .keyboardShortcut("f", modifiers: .command)
                    .background { Button("") { search() }.keyboardShortcut("f", modifiers: .control).opacity(0).accessibilityHidden(true) }
                if tools {
                bar("book", "Reading mode", on: editor.reading) { withAnimation(.snappy) { editor.reading.toggle() } }
                bar("square.and.arrow.up", "Share") { export() }
                    .disabled(!canExport)
                    .opacity(canExport ? 1 : 0.4)
                }
                bar("gearshape", "Settings") { ui.showSettings = true }
                // -><- shows the sections and pages; ↖↘ hides the panes again
                bar(nav == .hidden ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    nav == .hidden ? "Show sections and pages" : "Hide side panes") { toggleNav() }
                }
                .padding(.leading, Skin.on ? 14 : 0)
                .skinPanel(.chip, lean: 16)
                .layoutPriority(1)
            }
            if editor.reading {
                Button { withAnimation(.snappy) { editor.reading = false } } label: {
                    Label("Reading · Done", systemImage: "book")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
            } else if !Skin.on && tools {
                tabs
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 56)
        .background(TopBack())
    }

    private func search() {
        guard !ui.showSearch else { return }
        editor.saveOpenPages()
        ui.showSearch = true
    }

    private func bar(_ symbol: String, _ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .frame(width: Skin.on ? 38 : 42, height: 42)
                .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.selb : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

private struct SyncDot: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui

    var body: some View {
        Button { ui.showSettings = true } label: {
            HStack(spacing: 6) {
                // the cloud itself shows how sync is doing
                Image(systemName: symbol).foregroundStyle(color)
                Circle().fill(color).frame(width: 8, height: 8)
            }
            .frame(height: 38).padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sync: \(model.statusText)")
    }

    private var symbol: String {
        switch model.syncStatus {
        case .ok: return "checkmark.icloud"
        case .syncing, .connecting: return "arrow.triangle.2.circlepath.icloud"
        case .offline: return "icloud.slash"
        case .error: return "exclamationmark.icloud"
        case .off: return "icloud"
        }
    }

    private var color: Color {
        switch model.syncStatus {
        case .ok: return .green
        case .syncing, .connecting: return .yellow
        case .offline: return .orange
        case .error: return .red
        case .off: return Theme.mute
        }
    }
}

/// A short message at the bottom of the screen that goes away by itself.
struct NoticeView: View {
    let text: String?
    let done: () -> Void

    var body: some View {
        ZStack {
            if let text {
                Text(text)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(Theme.pane))
                    .overlay(Capsule().stroke(Theme.line))
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityIdentifier("notice")
                    .task(id: text) {
                        try? await Task.sleep(nanoseconds: 2_600_000_000)
                        withAnimation(.easeOut(duration: 0.2)) { done() }
                    }
            }
        }
        .animation(.spring(duration: 0.3), value: text)
        .allowsHitTesting(false)
    }
}

