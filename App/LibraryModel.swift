import Foundation
import UIKit
import Observation
import ShadowCore

/// The app's view of the library. Views read from here; every change is saved to files straight away
/// and sent to your server when it can be reached.
@Observable
@MainActor
final class LibraryModel {
    private(set) var library: Library?
    var problem: String?
    /// Bumped after every change to the tree (or a page that came from the server) so the lists redraw.
    /// Not bumped when the open page saves its ink: nothing in the lists changes then, and redrawing the whole
    /// screen at every pause in writing was the biggest cost of writing on a busy page.
    private(set) var revision = 0
    private(set) var syncStatus: SyncEngine.Status = .off
    /// changes waiting to be sent (the sync button and Settings show it)
    private(set) var pendingTotal = 0
    /// a quiet word at the bottom of the screen
    var notice: String?
    /// The groups and sections folded on this iPad. Every device has its own; it is no change to the notes, so it
    /// is not sent and gives nothing a new date.
    private(set) var closed: Set<String> = []
    @ObservationIgnored private let keepsClosed: Bool
    @ObservationIgnored let lifeMover = LifeMover()

    var serverAddress: String
    var pairingCode: String
    private(set) var syncOn: Bool

    @ObservationIgnored private var client: SyncClient?
    @ObservationIgnored private var pushWork: DispatchWorkItem?

    init() {
        let d = UserDefaults.standard
        serverAddress = d.string(forKey: "syncAddress") ?? ""
        pairingCode = d.string(forKey: "syncCode") ?? ""
        syncOn = d.bool(forKey: "syncOn")
        Load.start()
        CrashLog.shared.start()
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
            // everything here can be read or drawn again
            PDFCache.shared?.releaseMemory()
            PictureCache.clear()
            TemplateDrawing.clear()
        }
        // the automatic tests run on a throw-away library with a few sample pages
        let uiTest = ProcessInfo.processInfo.arguments.contains("-uitest")
        keepsClosed = !uiTest
        if uiTest { syncOn = false }
        do {
            let root = uiTest ? FileManager.default.temporaryDirectory.appendingPathComponent("uitest-" + UUID().uuidString)
                              : try FileStore.defaultRoot()
            let lib = Library(store: try FileStore(root: root))
            PDFCache.configure(store: lib.store, uiTest: uiTest)
            if !uiTest, let data = UserDefaults.standard.data(forKey: "paper.default"), let p = try? JSON.parse(data).object {
                lib.defaultPaper = p
            }
            if uiTest { Self.seed(lib); HangWatch.start(); HangWatch.watchEditing() }
            library = lib
            if !uiTest {
                if let ids = d.stringArray(forKey: "closed") { closed = Set(ids) } else {
                    // the first start with folding kept here: everything looks as it did
                    closed = Set(lib.items.values.filter(\.collapsed).map(\.id))
                    d.set(closed.sorted(), forKey: "closed")
                }
            }
            lib.onKeptBoth = { [weak self] _ in
                DispatchQueue.main.async {
                    self?.revision += 1
                    self?.refreshPending()
                    self?.notice = "This page was changed on two devices. Both copies were kept."
                }
            }
            let engine = SyncEngine(library: lib)
            engine.onLibraryChange = { [weak self] in
                self?.revision += 1
                self?.refreshPending()
            }
            // the sync button follows the status on its own; the lists are not redrawn for it
            engine.onStatus = { [weak self] s in
                self?.syncStatus = s
                self?.refreshPending()
            }
            engine.onAcknowledged = { [weak self] in self?.refreshPending() }
            // everything the server has is here: the old Life records can become the shared ones
            engine.onCaughtUp = { [weak self] in
                guard let self, !self.lifeMover.caughtUp else { return }
                self.lifeMover.caughtUp = true
                self.lifeMover.run(self)
                self.revision += 1
            }
            client = SyncClient(engine: engine)
            refreshPending()
            if !syncOn { lifeMover.run(self) }
            if syncOn { client?.start(address: serverAddress, code: pairingCode) }
            if !uiTest, !lib.state.filesChecked { findMissingFiles(lib) }
        } catch {
            problem = "Could not open your notes folder: \(error.localizedDescription)"
        }
    }

    /// Once: PDFs that were lost on their way before the app remembered them are asked for again.
    private func findMissingFiles(_ lib: Library) {
        let store = lib.store
        Task.detached(priority: .utility) { [weak self] in
            let ids = store.missingFiles()
            await MainActor.run {
                self?.want(files: Array(ids))
                lib.markFilesChecked()
            }
        }
    }

    func want(files: [String]) { client?.engine.want(files: files) }

    private static func seed(_ lib: Library) {
        guard let bag = try? lib.add(.bag, under: nil, title: "Test bag"),
              let book = try? lib.add(.book, under: bag.id, title: "Test book"),
              let sec = try? lib.add(.section, under: book.id, title: "Week 1"),
              let page = try? lib.add(.page, under: sec.id, title: "Test page"),
              var d = lib.doc(page.id) else { return }
        d.raw["paper"] = .object(["rule": "lines-college", "color": "blue", "a4": true, "orient": "p", "margin": true, "bg": .null])
        d.raw["blocks"] = .array([.object(["id": "b1", "x": 104, "y": 150, "w": 520, "html": "<h1>Ohm قانون أوم</h1><p>V = I × R</p><ul><li>one</li><li>two</li></ul>"])])
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3.5, points: [120, 400, 0.5, 220, 430, 0.7, 320, 410, 0.4]),
                     Stroke(tool: .hl, color: "#ffe14d", width: 18, points: [110, 178, 0.5, 400, 178, 0.5])]
        try? lib.saveLocal(d)

        // a well-used page: 4 A4 sheets full of handwriting (for the lag test)
        // (in its own section, so the other tests' pages and "next page" stay as they were)
        if let busySec = try? lib.add(.section, under: book.id, title: "Busy week"),
           let busy = try? lib.add(.page, under: busySec.id, title: "Busy page"), var b = lib.doc(busy.id) {
            b.raw["paper"] = .object(["rule": "lines-college", "color": "blue", "a4": true, "orient": "p", "margin": true, "bg": .null])
            b.strokes = busyStrokes()
            try? lib.saveLocal(b)
        }

        // tables and formulas, on a dark and on a white page; the first one's title says how the text checks went
        if let textSec = try? lib.add(.section, under: book.id, title: "Text week") {
            let result = TextSelfCheck.run()
            for (title, bg) in [(result.isEmpty ? "Text checks passed" : result, JSON.null), ("White table page", "#ffffff")] {
                guard let p = try? lib.add(.page, under: textSec.id, title: title), var t = lib.doc(p.id) else { continue }
                t.raw["paper"] = .object(["rule": "none", "color": "blue", "a4": false, "orient": "p", "margin": true, "bg": bg])
                t.raw["blocks"] = .array([.object(["id": "t1", "x": 64, "y": 130, "w": 560, "html": .string(TextSelfCheck.page)])])
                try? lib.saveLocal(t)
            }
            // the same box as it is exported: on white paper, in a PDF
            let view = BoxContentView()
            view.show(BoxLayout(HTML.parts(TextSelfCheck.page), width: 460, look: BoxLook(light: true, white: true)))
            let made = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
                ctx.beginPage()
                ctx.cgContext.translateBy(x: 60, y: 60)
                view.drawVector(in: ctx.cgContext)
            }
            if let info = try? PDFInfo.read(made) {
                let id = Library.newFileId()
                if (try? lib.store.saveFile(FileMeta(id: id, name: "Table PDF.pdf", type: "application/pdf", size: made.count), bytes: made)) != nil {
                    lib.addSavedFile(id)
                    _ = try? lib.addPDFPage(under: textSec.id, name: "Table PDF", fileId: id, pages: info.pages)
                }
            }
        }
        // another bag, to go there and back; and one with nothing in it
        if ProcessInfo.processInfo.arguments.contains("-uitest-bags"), let b = try? lib.add(.bag, under: nil, title: "Second bag"),
           let k = try? lib.add(.book, under: b.id, title: "Second book"), let s = try? lib.add(.section, under: k.id, title: "Second week") {
            _ = try? lib.add(.page, under: s.id, title: "Second page")
            _ = try? lib.add(.bag, under: nil, title: "Empty bag")
        }
        if ProcessInfo.processInfo.arguments.contains("-uitest-chat") { UIPasteboard.general.string = TextSelfCheck.chat }

        // a picture among the words, as the PC version saves it
        if ProcessInfo.processInfo.arguments.contains("-uitest-pictures"), let sec = try? lib.add(.section, under: book.id, title: "Picture week") {
            for (title, bg) in [("A long title that does not fit on one line of the page and goes on below", JSON.null), ("Pictures", "#ffffff")] {
                guard let p = try? lib.add(.page, under: sec.id, title: title), var d = lib.doc(p.id) else { continue }
                let made = TextSelfCheck.picturePage(TextSelfCheck.picture)
                d.raw["paper"] = .object(["rule": "lines-college", "gap": 23.5, "line": "#d0d0d8", "color": "blue", "a4": false, "orient": "p", "margin": true, "bg": bg])
                d.raw["blocks"] = .array(made.blocks)
                d.raw["images"] = .array(made.images)
                try? lib.saveLocal(d)
            }
        }

        // more bags and books, to be dragged about
        if ProcessInfo.processInfo.arguments.contains("-uitest-tree") {
            _ = try? lib.add(.group, under: bag.id, title: "Exams")
            for t in ["Chemistry", "Physics"] { _ = try? lib.add(.book, under: bag.id, title: t) }
            _ = try? lib.add(.bag, under: nil, title: "Second bag")
        }

        if ProcessInfo.processInfo.arguments.contains("-uitest-oldlife") { seedOldLife(lib) }

        // a 40-page PDF with big page numbers and busy content, like lecture slides
        let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842)).pdfData { ctx in
            for n in 1...40 {
                ctx.beginPage()
                let c = ctx.cgContext
                for k in 0..<60 {
                    c.setFillColor(UIColor(hue: CGFloat(k % 12) / 12, saturation: 0.5, brightness: 0.9, alpha: 1).cgColor)
                    c.fillEllipse(in: CGRect(x: (k * 37) % 560, y: 200 + (k * 53) % 600, width: 14, height: 14))
                }
                ("Page \(n)" as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 64), .foregroundColor: UIColor.black])
                ("Ohm's law  V = I × R  قانون أوم" as NSString).draw(at: CGPoint(x: 60, y: 150), withAttributes: [.font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.darkGray])
            }
        }
        if let info = try? PDFInfo.read(pdf) {
            let id = Library.newFileId()
            if (try? lib.store.saveFile(FileMeta(id: id, name: "Test PDF.pdf", type: "application/pdf", size: pdf.count), bytes: pdf)) != nil {
                lib.addSavedFile(id)
                _ = try? lib.addPDFPage(under: sec.id, name: "Test PDF", fileId: id, pages: info.pages)
            }
        }
    }

    /// Life records as the first version kept them.
    private static func seedOldLife(_ lib: Library) {
        let today = LifeDates.wall, month = LifeDate.month(today), photo = Library.newFileId()
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
            UIColor.systemYellow.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 320, y: 170, width: 260, height: 260))
        }
        if (try? lib.store.saveFile(FileMeta(id: photo, name: "Journal photo.jpg", type: "image/jpeg", size: picture.count), bytes: picture)) != nil { lib.addSavedFile(photo) }
        let old = [
            "life-habits": #"{"habits":[{"id":"h1","name":"Old habit","notes":"","repeats":"daily","weekdays":[],"every":3,"target":1,"unit":"times","start":"2026-12-01","pauses":[]}]}"#,
            "life-log-" + month: #"{"month":"\#(month)","counts":{"h1":{"\#(today)":1}}}"#,
            "life-day-" + today: #"{"date":"\#(today)","tasks":[{"id":"a","title":"Old task","list":"main","done":false,"subtasks":[],"state":"open"}],"blocks":[{"id":"b","task":"a","period":2,"minutes":45}]}"#,
            "life-journal-" + today: #"{"date":"\#(today)","title":"Old day","text":"one\nيوم جميل","photos":["\#(photo)"]}"#,
        ]
        for (id, text) in old {
            guard let life = try? JSON.parse(Data(text.utf8)) else { continue }
            try? lib.saveLocal(Doc(raw: ["id": .string(id), "life": life], strokes: []))
        }
    }

    /// Made-up handwriting over A4 sheets 1, 2, 4 and 5 (one stroke per word, ~1000 strokes) and a few highlights.
    static func busyStrokes() -> [Stroke] {
        var out: [Stroke] = []
        let pw = Paper.a4Width, ph = Paper.a4Height
        for (c, r) in [(0, 0), (0, 1), (1, 0), (1, 1)] {
            let ox = Double(c) * pw, oy = Double(r) * ph
            var line = 0
            var y = 150.0
            while y < ph - 60 {
                var x = 110.0
                while x < pw - 110 {
                    for part in 0..<1 {
                        var pts: [Double] = []
                        for k in 0..<24 {
                            let t = Double(k)
                            pts += [ox + x + Double(part) * 26 + t * 1.1,
                                    oy + y - 10 + 10 * sin(t * 0.9 + Double(line + part)),
                                    0.3 + 0.4 * abs(sin(t * 0.37))]
                        }
                        out.append(Stroke(tool: .pen, color: "auto", width: 2.5, points: pts))
                    }
                    x += 66
                }
                if line % 6 == 2 {
                    out.append(Stroke(tool: .hl, color: "#ffe14d", width: 18, points: [ox + 105, oy + y - 8, 0.5, ox + pw - 110, oy + y - 8, 0.5]))
                }
                line += 1
                y += 32
            }
        }
        return out
    }

    /// "Always create pages like this": new pages start with this paper.
    func setDefaultPaper(_ paper: [String: JSON]) {
        library?.defaultPaper = paper
        if let data = try? JSON.object(paper).data() { UserDefaults.standard.set(data, forKey: "paper.default") }
    }

    // MARK: PDFs

    enum ImportProblem: LocalizedError {
        case unreadable, notAPDF, locked, empty
        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn't read that file."
            case .notAPDF: return "That file isn't a PDF."
            case .locked: return "That PDF is locked with a password. Unlock it first (for example in Files or Preview)."
            case .empty: return "That PDF has no pages."
            }
        }
    }

    /// Read a PDF (from Files, another app or iCloud) and store it, in the background so the app never freezes.
    /// Returns the stored file's id, its name and page sizes.
    func storePDF(_ url: URL) async throws -> (id: String, name: String, pages: [[Double]]) {
        guard let library else { throw ImportProblem.unreadable }
        let store = library.store
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.deletingPathExtension().lastPathComponent
        let fileName = url.lastPathComponent
        let result: (String, [[Double]]) = try await Task.detached(priority: .userInitiated) {
            // the coordinator downloads the file first if it is only in iCloud
            var data: Data?
            var coordError: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordError) { u in
                data = try? Data(contentsOf: u)
            }
            guard let data else { throw ImportProblem.unreadable }
            let info: PDFInfo.Result
            do { info = try PDFInfo.read(data) } catch let p as PDFInfo.Problem {
                switch p {
                case .locked: throw ImportProblem.locked
                case .empty: throw ImportProblem.empty
                case .notAPDF: throw ImportProblem.notAPDF
                }
            }
            let id = Library.newFileId()
            try store.saveFile(FileMeta(id: id, name: fileName, type: "application/pdf", size: data.count), bytes: data)
            return (id, info.pages)
        }.value
        library.addSavedFile(result.0)
        return (result.0, name, result.1)
    }

    /// A new page in `sectionId` that is the PDF.
    func importPDFPage(_ url: URL, into sectionId: String) async throws -> Item {
        let f = try await storePDF(url)
        guard let library else { throw ImportProblem.unreadable }
        if let s = library.items[sectionId], isClosed(s.id) { setCollapsed(sectionId, false) }
        let page = try library.addPDFPage(under: sectionId, name: f.name, fileId: f.id, pages: f.pages)
        didSaveLocally()
        return page
    }

    // MARK: sync

    func connect() {
        guard !serverAddress.trimmingCharacters(in: .whitespaces).isEmpty,
              !pairingCode.trimmingCharacters(in: .whitespaces).isEmpty else {
            problem = "Enter the server address and the pairing code first."
            return
        }
        syncOn = true
        saveSettings()
        client?.start(address: serverAddress, code: pairingCode)
    }

    private func saveSettings() {
        let d = UserDefaults.standard
        d.set(serverAddress, forKey: "syncAddress")
        d.set(pairingCode, forKey: "syncCode")
        d.set(syncOn, forKey: "syncOn")
    }

    func disconnect() {
        syncOn = false
        saveSettings()
        client?.stop()
    }

    func wake() { client?.wake() }

    /// Something was saved that the lists show (a new PDF page, your templates): redraw them, and send it.
    func didSaveLocally() {
        revision += 1
        pageSaved()
    }

    /// The open page saved its ink: send it to the server once you have stopped writing for a while (not after
    /// every pause: the whole page is sent each time, and the radio costs battery). The lists are not redrawn.
    func pageSaved() {
        refreshPending()
        pushWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.pushNow() }
        pushWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 15 * Load.patience, execute: w)
    }

    /// Send what is waiting now (the app is going to the background, for example).
    func pushNow() {
        pushWork?.cancel(); pushWork = nil
        client?.engine.push()
    }

    /// The app is leaving the screen: send what waits, and ask iOS for the seconds that takes.
    func pushBeforeSleep() {
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        let begun = task
        pushNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { UIApplication.shared.endBackgroundTask(begun) }
    }

    func sendEverythingAgain() {
        library?.queueEverything()
        revision += 1
        refreshPending()
        client?.engine.push()
    }

    var pendingCount: Int { pendingTotal }

    private func refreshPending() {
        guard let l = library else { return }
        let n = l.pendingItems.count + l.pendingDocs.count + l.pendingFiles.count
        if n != pendingTotal { pendingTotal = n }
    }

    var counts: (pages: Int, files: Int) {
        _ = revision
        guard let l = library else { return (0, 0) }
        return (l.items.values.filter { $0.type == .page && !$0.deleted }.count, l.store.fileIds().count)
    }

    var statusText: String {
        switch syncStatus {
        case .off: return "Sync is off"
        case .offline: return pendingCount > 0 ? "Server not reachable · \(pendingCount) changes waiting" : "Server not reachable · will retry"
        case .connecting: return "Connecting…"
        case .syncing: return "Syncing…"
        case .ok: return "Up to date"
        case .error(let m): return m
        }
    }

    // MARK: reading

    func children(of parentId: String?) -> [Item] {
        _ = revision
        let all = library?.children(of: parentId) ?? []
        // (the Life bag is built in: its record only holds the journal)
        return parentId == nil ? all.filter { $0.id != LifeJournal.bag } : all
    }

    func item(_ id: String?) -> Item? {
        _ = revision
        guard let id else { return nil }
        return library?.items[id]
    }

    func deletedItems() -> [Item] {
        _ = revision
        return library?.deletedItems() ?? []
    }

    func path(of id: String) -> String {
        library?.path(of: id).joined(separator: " › ") ?? ""
    }

    /// Places an item could be moved into.
    func moveTargets(for item: Item) -> [Item] {
        _ = revision
        guard let library, let t = item.type else { return [] }
        return library.items.values
            .filter { !$0.deleted && Self.childTypes(of: $0.type).contains(t) && !library.isInside($0.id, item.id) && !library.isInside($0.id, LifeJournal.bag) }
            .sorted { path(of: $0.id).localizedStandardCompare(path(of: $1.id)) == .orderedAscending }
    }

    /// What can be created inside an item of this type.
    static func childTypes(of type: ItemType?) -> [ItemType] {
        switch type {
        case nil: return [.bag]
        case .bag?: return [.book, .group]
        case .group?: return [.book]
        case .book?: return [.section]
        case .section?: return [.page]
        case .page?: return []
        }
    }

    var folderDescription: String { "Files › On My iPad › SHIORI" }

    // MARK: changes

    @discardableResult
    func add(_ type: ItemType, under parentId: String?) -> Item? {
        var made: Item?
        perform { made = try $0.add(type, under: parentId, title: type == .page ? "" : "New \(type.label.lowercased())") }
        return made
    }

    /// The first book in the tree (bags, then their groups), for when nothing is open yet.
    func firstBook() -> Item? {
        func walk(_ parent: String?) -> Item? {
            for it in children(of: parent) {
                if it.type == .book { return it }
                if it.type == .bag || it.type == .group, let b = walk(it.id) { return b }
            }
            return nil
        }
        return walk(nil)
    }

    // (the Life bag and its journal belong to the app)
    func rename(_ id: String, to title: String) { if !LifeJournal.isFixed(id) { change(id) { $0.title = title } } }
    func setColor(_ id: String, _ hex: String?) { change(id) { $0.color = hex } }
    func setCollapsed(_ id: String, _ collapsed: Bool) {
        guard isClosed(id) != collapsed else { return }
        if collapsed { closed.insert(id) } else { closed.remove(id) }
        if keepsClosed { UserDefaults.standard.set(closed.sorted(), forKey: "closed") }
    }
    func isClosed(_ id: String) -> Bool { closed.contains(id) }
    func delete(_ id: String) { if !LifeJournal.isFixed(id) { change(id) { $0.deleted = true } } }
    func restore(_ id: String) { perform { try $0.restore(id) } }
    func shift(_ id: String, by step: Int) {
        // (the first bag stays behind the built-in one)
        if step < 0, children(of: nil).first?.id == id { return }
        perform { try $0.shift(id, by: step) }
    }
    /// The journal's page of a day, made if it is not there.
    func openJournal(_ date: String) -> String? {
        var id: String?
        perform { id = try $0.openJournal(date) }
        return id
    }
    /// The journal's days, newest first.
    func journal() -> [Item] {
        children(of: LifeJournal.book).flatMap { children(of: $0.id) }
            .filter { $0.type == .page && LifeJournal.date($0.id) != nil }.sorted { $0.id > $1.id }
    }
    func setListPicture(_ page: String, _ picture: String?) { change(page) { $0.raw["thumb"] = picture.map(JSON.string) } }
    /// Where something dragged in the lists would go, and putting it there.
    func drop(_ id: String, over target: String, part: Double) -> TreeDrop? { let c = closed; return library?.drop(id, over: target, part: part) { c.contains($0) } }
    func dropAtEnd(_ id: String, of parentId: String?) -> TreeDrop? { let c = closed; return library?.dropAtEnd(id, of: parentId) { c.contains($0) } }
    func place(_ id: String, _ to: TreeDrop) { let c = closed; perform { try $0.place(id, to) { c.contains($0) } } }
    func move(_ id: String, into parentId: String?) { if !LifeJournal.isFixed(id) { perform { try $0.move(id, under: parentId) } } }

    private func change(_ id: String, _ edit: (inout Item) -> Void) {
        guard let library, var it = library.items[id] else { return }
        edit(&it)
        perform { try $0.update(it) }
    }

    private func perform(_ body: (Library) throws -> Void) {
        guard let library else { return }
        do {
            try body(library)
            revision += 1
            refreshPending()
            client?.engine.push()
        } catch {
            problem = "Could not save: \(error.localizedDescription)"
        }
    }
}

extension ItemType {
    var label: String {
        switch self {
        case .bag: return "Bag"
        case .group: return "Book group"
        case .book: return "Book"
        case .section: return "Section"
        case .page: return "Page"
        }
    }

    var symbol: String {
        switch self {
        case .bag: return "bag"
        case .group: return "books.vertical"
        case .book: return "book.closed"
        case .section: return "folder"
        case .page: return "doc.text"
        }
    }
}

/// The colours offered for bags, books and sections (same as the web app's palette).
let itemColors: [(name: String, hex: String)] = [
    ("Red", "#e5534b"), ("Orange", "#f0883e"), ("Yellow", "#d4a72c"), ("Green", "#57ab5a"),
    ("Teal", "#39c5cf"), ("Blue", "#539bf5"), ("Purple", "#986ee2"), ("Pink", "#e275ad"),
]
