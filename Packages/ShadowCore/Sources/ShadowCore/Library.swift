import Foundation

/// The library tree in memory, read from and saved to a `FileStore`.
/// Every change made on this iPad is also remembered as "pending" until the server confirms it.
public final class Library: @unchecked Sendable {
    public enum Kind: String, Sendable { case items, docs, files }

    public let store: FileStore
    public private(set) var items: [String: Item] = [:] { didSet { childIndex = nil } }
    public private(set) var state: FileStore.State
    public private(set) var pendingItems: Set<String>
    public private(set) var pendingDocs: Set<String>
    public private(set) var pendingFiles: Set<String>

    /// the newest copy of pages saved here lately (the open ones), so they are not read from disk again after
    /// every save; pages whose file is still being written are always kept
    private var docCache: [String: Doc] = [:]
    /// most recent last
    private var cacheOrder: [String] = []
    /// how many background writes of each page are still on their way
    private var writing: [String: Int] = [:]
    private let cacheLimit = 6
    private let io = DispatchQueue(label: "shadow-note.save", qos: .userInitiated)
    /// `updatedAt` of every page changed since the app started (saved here or arrived from the server), so the
    /// screen can tell whether the open page changed without reading it from disk
    private var stamps: [String: Double] = [:]
    /// children of each parent, in order (built on first use after a change; "" = the bags)
    private var childIndex: [String: [Item]]?
    /// `batch` is running: the sync state file is written once at its end
    private var holding = 0
    private var needsPersist = false

    public init(store: FileStore) {
        self.store = store
        let s = store.loadState()
        state = s
        pendingItems = Set(s.pendingItems)
        pendingDocs = Set(s.pendingDocs)
        pendingFiles = Set(s.pendingFiles)
        for it in store.loadItems() { items[it.id] = it }
    }

    public var device: String { state.device }
    public var hasPending: Bool { !pendingItems.isEmpty || !pendingDocs.isEmpty || !pendingFiles.isEmpty }

    // MARK: reading the tree

    /// Children of a parent (nil = the bags), not deleted, in order.
    /// The lists screens ask for this many times per redraw: all of them are made in one pass after a change.
    public func children(of parentId: String?) -> [Item] {
        if childIndex == nil {
            var idx: [String: [Item]] = [:]
            for it in items.values where !it.deleted { idx[Self.parentKey(it.parentId), default: []].append(it) }
            for k in Array(idx.keys) { idx[k]?.sort { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order } }
            childIndex = idx
        }
        return childIndex?[Self.parentKey(parentId)] ?? []
    }

    private static func parentKey(_ id: String?) -> String { id.map { "#" + $0 } ?? "" }

    /// Everything in the Recycle bin, most recently deleted first.
    public func deletedItems() -> [Item] {
        items.values.filter(\.deleted).sorted { $0.updatedAt > $1.updatedAt }
    }

    /// True when `id` is `ancestor` or lies somewhere inside it.
    public func isInside(_ id: String, _ ancestor: String) -> Bool {
        var cur: String? = id
        var guardCount = 0
        while let c = cur, guardCount < 64 {
            if c == ancestor { return true }
            cur = items[c]?.parentId
            guardCount += 1
        }
        return false
    }

    /// Titles from the bag down to this item.
    public func path(of id: String) -> [String] {
        var out: [String] = []
        var cur: String? = id
        var guardCount = 0
        while let c = cur, let it = items[c], guardCount < 64 {
            out.insert(it.title.isEmpty ? "Untitled" : it.title, at: 0)
            cur = it.parentId
            guardCount += 1
        }
        return out
    }

    // MARK: changes made on this iPad

    @discardableResult
    public func add(_ type: ItemType, under parentId: String?, title: String) throws -> Item {
        let last = children(of: parentId).last?.order ?? 0
        let it = Item(type: type, parentId: parentId, title: title, order: last + 1, device: device)
        try saveLocal(it)
        if type == .page {
            var d = Doc(id: it.id, device: device)
            if let p = defaultPaper { d.raw["paper"] = .object(p) }
            try saveLocal(d)
        }
        return it
    }

    /// The paper new pages start with ("Always create pages like this"); nil = the standard paper.
    public var defaultPaper: [String: JSON]?

    /// Save a change made on this iPad.
    public func update(_ item: Item) throws {
        var it = item
        it.touch(device: device)
        try saveLocal(it)
    }

    public func restore(_ id: String) throws {
        guard var it = items[id] else { return }
        it.deleted = false
        try update(it)
    }

    /// Put an item under a new parent, at a position among its new siblings (nil = at the end).
    public func move(_ id: String, under parentId: String?, at index: Int? = nil) throws {
        guard var it = items[id] else { return }
        if let p = parentId, isInside(p, id) { return } // never inside itself
        let sibs = children(of: parentId).filter { $0.id != id }
        let i = min(max(index ?? sibs.count, 0), sibs.count)
        let before = i > 0 ? sibs[i - 1].order : (sibs.first.map { $0.order - 2 } ?? 0)
        let after = i < sibs.count ? sibs[i].order : before + 2
        it.parentId = parentId
        it.order = (before + after) / 2
        if i > 0, i < sibs.count, !(before < it.order && it.order < after) {
            // no room between the two (the same number on both): count them all again
            for (k, s) in sibs.enumerated() {
                let n = Double(k < i ? k + 1 : k + 2)
                if s.order != n { var m = s; m.order = n; try update(m) }
            }
            it.order = Double(i + 1)
        }
        try update(it)
    }

    /// Move one place up (-1) or down (+1) among its siblings.
    public func shift(_ id: String, by step: Int) throws {
        guard let it = items[id] else { return }
        let sibs = children(of: it.parentId)
        guard let i = sibs.firstIndex(where: { $0.id == id }) else { return }
        let j = i + step
        guard j >= 0, j < sibs.count else { return }
        var a = sibs[i], b = sibs[j]
        let oa = a.order, ob = b.order
        a.order = ob; b.order = oa == ob ? ob + Double(step) * 0.5 : oa
        try update(a)
        try update(b)
    }

    /// Save a page changed on this iPad.
    public func saveLocal(_ doc: Doc) throws {
        var d = doc
        d.touch(device: device)
        try store.save(d)
        remember(d)
        if pendingDocs.insert(d.id).inserted { persist() }
    }

    /// The newest copy of a page, including one that is still being written to disk.
    public func doc(_ id: String) -> Doc? { docCache[id] ?? store.loadDoc(id: id) }

    /// The page if it is in memory (nil: read it from `store`, which may be done on any thread).
    public func cachedDoc(_ id: String) -> Doc? { docCache[id] }

    /// When the page last changed, if it changed since the app started (nil: it is as it was on disk then).
    /// Free to ask: nothing is read.
    public func docStamp(_ id: String) -> Double? { stamps[id] }

    /// Save a page changed on this iPad without making you wait: the file is written in the background,
    /// `done` runs on the main thread when it is on disk. Returns the page as saved.
    @discardableResult
    public func saveLocalInBackground(_ doc: Doc, done: @escaping (Bool) -> Void) -> Doc {
        var d = doc
        d.touch(device: device)
        remember(d)
        writing[d.id, default: 0] += 1
        if pendingDocs.insert(d.id).inserted { persist() }
        let store = self.store, saved = d
        io.async {
            let ok = (try? store.save(saved)) != nil
            DispatchQueue.main.async { [weak self] in
                if let self {
                    let left = (self.writing[saved.id] ?? 1) - 1
                    self.writing[saved.id] = left > 0 ? left : nil
                    self.trimCache()
                }
                done(ok)
            }
        }
        return d
    }

    /// Keep this copy as the newest one in memory.
    private func remember(_ d: Doc) {
        stamps[d.id] = d.updatedAt
        docCache[d.id] = d
        cacheOrder.removeAll { $0 == d.id }
        cacheOrder.append(d.id)
        trimCache()
    }

    private func forget(_ id: String) {
        docCache[id] = nil
        cacheOrder.removeAll { $0 == id }
    }

    /// Let go of the oldest pages beyond the limit (never one that is still being written).
    private func trimCache() {
        var extra = cacheOrder.count - cacheLimit
        var i = 0
        while extra > 0, i < cacheOrder.count {
            let id = cacheOrder[i]
            if writing[id] == nil { docCache[id] = nil; cacheOrder.remove(at: i); extra -= 1 } else { i += 1 }
        }
    }

    /// Wait until every background write is on disk.
    public func finishWrites() { io.sync {} }

    /// Add a file (a PDF) from this iPad.
    public func addFile(_ meta: FileMeta, bytes: Data) throws {
        try store.saveFile(meta, bytes: bytes)
        pendingFiles.insert(meta.id)
        persist()
    }

    /// A new PDF id, like the web app's (`f…`).
    public static func newFileId() -> String { "f" + newId() }

    /// Remember a file that is already written to the store (big PDFs are written in the background first).
    public func addSavedFile(_ id: String) {
        guard store.hasFile(id: id) else { return }
        pendingFiles.insert(id)
        persist()
    }

    /// A page that is a PDF, exactly as the web app makes it: no rule lines, the PDF 794 wide at (40, 110).
    @discardableResult
    public func addPDFPage(under sectionId: String, name: String, fileId: String, pages: [[Double]]) throws -> Item {
        let last = children(of: sectionId).last?.order ?? 0
        var it = Item(type: .page, parentId: sectionId, title: name, order: last + 1, device: device)
        it.raw["kind"] = .string("pdf")
        try saveLocal(it)
        var d = Doc(id: it.id, device: device)
        d.raw["paper"] = .object(["rule": "none", "color": "blue", "a4": false, "orient": "p", "margin": false, "bg": .null])
        d.raw["pdfs"] = .array([Self.pdfEntry(fileId: fileId, name: name, x: 40, y: 110, w: 794, pages: pages)])
        try saveLocal(d)
        return it
    }

    public static func pdfEntry(fileId: String, name: String, x: Double, y: Double, w: Double, pages: [[Double]]) -> JSON {
        .object(["id": .string(newId()), "file": .string(fileId), "name": .string(name), "x": .number(x), "y": .number(y),
                 "w": .number(w), "pages": .array(pages.map { .array($0.map(JSON.number)) })])
    }

    // MARK: copies that came from the server

    /// Keeps the incoming item only if it is newer than ours.
    @discardableResult
    public func merge(_ incoming: Item) throws -> Bool {
        if let cur = items[incoming.id],
           !isNewer(updatedAt: incoming.updatedAt, dev: incoming.dev, than: cur.updatedAt, dev: cur.dev) { return false }
        try store.save(incoming)
        items[incoming.id] = incoming
        return true
    }

    /// Same rule for pages.
    @discardableResult
    public func merge(_ incoming: Doc) throws -> Bool {
        if let cur = doc(incoming.id),
           !isNewer(updatedAt: incoming.updatedAt, dev: incoming.dev, than: cur.updatedAt, dev: cur.dev) { return false }
        try store.save(incoming)
        if writing[incoming.id] == nil { forget(incoming.id) } else { remember(incoming) }
        stamps[incoming.id] = incoming.updatedAt
        return true
    }

    public func storeIncomingFile(_ meta: FileMeta, bytes: Data) throws {
        try store.saveFile(meta, bytes: bytes)
    }

    // MARK: sync bookkeeping

    public func isPending(_ kind: Kind, _ id: String) -> Bool {
        switch kind {
        case .items: return pendingItems.contains(id)
        case .docs: return pendingDocs.contains(id)
        case .files: return pendingFiles.contains(id)
        }
    }

    public func clearPending(_ kind: Kind, _ id: String) {
        switch kind {
        case .items: pendingItems.remove(id)
        case .docs: pendingDocs.remove(id)
        case .files: pendingFiles.remove(id)
        }
        persist()
    }

    /// Send everything on this iPad again (first connection, or on request).
    /// `except` holds "items:<id>" / "docs:<id>" / "files:<id>" keys that need not be sent.
    public func queueEverything(except: Set<String> = []) {
        pendingItems = Set(items.keys.filter { !except.contains("items:" + $0) })
        pendingDocs = Set(store.docIds().filter { !except.contains("docs:" + $0) })
        pendingFiles = Set(store.fileIds().filter { !except.contains("files:" + $0) })
        persist()
    }

    public func setSyncRev(_ rev: Double) {
        guard rev > state.syncRev else { return }
        state.syncRev = rev
        persist()
    }

    public func markSyncedOnce() {
        state.syncedOnce = true
        persist()
    }

    private func saveLocal(_ it: Item) throws {
        try store.save(it)
        items[it.id] = it
        pendingItems.insert(it.id)
        persist()
    }

    /// Many changes at once (a batch from the server): the sync state file is written once, at the end.
    public func batch(_ body: () -> Void) {
        holding += 1
        body()
        holding -= 1
        if holding == 0 && needsPersist { needsPersist = false; persist() }
    }

    private func persist() {
        if holding > 0 { needsPersist = true; return }
        state.pendingItems = pendingItems.sorted()
        state.pendingDocs = pendingDocs.sorted()
        state.pendingFiles = pendingFiles.sorted()
        try? store.saveState(state)
    }
}
