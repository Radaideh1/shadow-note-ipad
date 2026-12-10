import Foundation
import Observation
import ShadowCore

/// The app's view of the library. Views read from here; every change is saved to files straight away
/// and sent to your server when it can be reached.
@Observable
@MainActor
final class LibraryModel {
    private(set) var library: Library?
    var problem: String?
    /// Bumped after every change so the lists redraw.
    private(set) var revision = 0
    private(set) var syncStatus: SyncEngine.Status = .off

    var serverAddress: String
    var pairingCode: String
    private(set) var syncOn: Bool

    @ObservationIgnored private var client: SyncClient?

    init() {
        let d = UserDefaults.standard
        serverAddress = d.string(forKey: "syncAddress") ?? ""
        pairingCode = d.string(forKey: "syncCode") ?? ""
        syncOn = d.bool(forKey: "syncOn")
        // the automatic tests run on a throw-away library with a few sample pages
        let uiTest = ProcessInfo.processInfo.arguments.contains("-uitest")
        if uiTest { syncOn = false }
        do {
            let root = uiTest ? FileManager.default.temporaryDirectory.appendingPathComponent("uitest-" + UUID().uuidString)
                              : try FileStore.defaultRoot()
            let lib = Library(store: try FileStore(root: root))
            if uiTest { Self.seed(lib) }
            library = lib
            let engine = SyncEngine(library: lib)
            engine.onLibraryChange = { [weak self] in self?.revision += 1 }
            engine.onStatus = { [weak self] s in
                self?.syncStatus = s
                self?.revision += 1
            }
            client = SyncClient(engine: engine)
            if syncOn { client?.start(address: serverAddress, code: pairingCode) }
        } catch {
            problem = "Could not open your notes folder: \(error.localizedDescription)"
        }
    }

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

    /// The open page saved its ink: refresh and send it to the server.
    func didSaveLocally() {
        revision += 1
        client?.engine.push()
    }

    func sendEverythingAgain() {
        library?.queueEverything()
        revision += 1
        client?.engine.push()
    }

    var pendingCount: Int {
        _ = revision
        guard let l = library else { return 0 }
        return l.pendingItems.count + l.pendingDocs.count + l.pendingFiles.count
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
        return library?.children(of: parentId) ?? []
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
            .filter { !$0.deleted && Self.childTypes(of: $0.type).contains(t) && !library.isInside($0.id, item.id) }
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

    func pageSummary(_ id: String) -> String {
        _ = revision
        guard let doc = library?.store.loadDoc(id: id) else { return "Empty page" }
        let s = doc.strokes.count, t = doc.blocks.count, i = doc.images.count, p = doc.pdfs.count
        return "\(s) ink strokes · \(t) text boxes · \(i) pictures · \(p) PDFs"
    }

    var folderDescription: String { "Files › On My iPad › Shadow Note" }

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

    func rename(_ id: String, to title: String) { change(id) { $0.title = title } }
    func setColor(_ id: String, _ hex: String?) { change(id) { $0.color = hex } }
    func setCollapsed(_ id: String, _ collapsed: Bool) {
        guard item(id)?.collapsed != collapsed else { return }
        change(id) { $0.collapsed = collapsed }
    }
    func delete(_ id: String) { change(id) { $0.deleted = true } }
    func restore(_ id: String) { perform { try $0.restore(id) } }
    func shift(_ id: String, by step: Int) { perform { try $0.shift(id, by: step) } }
    func move(_ id: String, into parentId: String?) { perform { try $0.move(id, under: parentId) } }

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
