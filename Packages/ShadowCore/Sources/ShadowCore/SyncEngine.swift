import Foundation

/// Whatever carries messages to the server (a WebSocket in the app, a fake in tests).
public protocol SyncTransport: AnyObject {
    func send(_ text: String)
}

/// Speaks the Shadow Note sync protocol (see docs/FORMAT.md). It does not open connections itself:
/// the app tells it when a connection opens or closes and hands it every message that arrives.
public final class SyncEngine {
    public enum Status: Equatable, Sendable {
        case off, offline, connecting, syncing, ok
        case error(String)
    }

    public let library: Library
    public weak var transport: SyncTransport?
    public private(set) var status: Status = .off {
        didSet { if status != oldValue { onStatus?(status) } }
    }
    public var onStatus: ((Status) -> Void)?
    /// Called when something arrived from the server and was saved.
    public var onLibraryChange: (() -> Void)?
    /// Called when the server confirmed what we sent (fewer changes are waiting).
    public var onAcknowledged: (() -> Void)?
    /// Everything the server had is here (once in each connection).
    public var onCaughtUp: (() -> Void)?

    /// A push is on its way and not acknowledged yet.
    public private(set) var busy = false
    public private(set) var busySince: Date?
    /// Files asked for in this connection.
    public private(set) var requestedFiles: Set<String> = []
    public var maxDocsPerPush = 20
    /// A page changed less than this long ago (ms) is still being written on: it is not sent again as soon as the
    /// server confirms the copy before it. Without this a page was sent whole, over and over, while you wrote.
    public var rest = 0.0
    /// When set, messages are turned into text on this (serial) queue and handed to the transport on the main
    /// thread in the same order, so a big page never holds up the screen. Nil (the tests): right away.
    public var encodeQueue: DispatchQueue?

    private var sent: [String: Double] = [:]
    /// counts connections (opened and closed), so late messages never go to the wrong one
    private var connection = 0
    /// what arrived from the server in this connection (no need to send it back)
    private var received: Set<String> = []

    public init(library: Library) { self.library = library }

    // MARK: connection

    /// The connection is open: introduce ourselves.
    public func opened(code: String) {
        connection += 1
        busy = false; busySince = nil; sent.removeAll(); requestedFiles.removeAll(); received.removeAll()
        // trying again while the PC is out of reach stays "not reachable": it turns to "connecting" when it answers
        if status != .offline { status = .connecting }
        send(.object(["t": "hello",
                      "code": .string(code.trimmingCharacters(in: .whitespacesAndNewlines)),
                      "dev": .string(library.device),
                      "since": .number(library.state.syncRev)]))
    }

    /// The connection is gone (we will try again later), or sync was switched off.
    public func closed(switchedOff: Bool = false) {
        connection += 1
        busy = false; busySince = nil
        if switchedOff { status = .off; return }
        if case .error = status { return }
        status = .offline
    }

    /// Something went wrong before the server could answer (a bad address, for example).
    public func failed(_ message: String) { busy = false; status = .error(message) }

    /// A push got no answer for a long time: send again.
    public func unstick() {
        guard busy else { return }
        busy = false; busySince = nil
        push()
    }

    // MARK: messages from the server

    public func receive(_ text: String) {
        guard let m = try? JSON.parse(Data(text.utf8)) else { return }
        receive(message: m)
    }

    /// A message already read from its text (the app reads big messages in the background).
    public func receive(message m: JSON) {
        if status == .offline { status = .connecting }
        // a batch changes many things: the sync state file is written once, not once per thing
        library.batch { handle(m) }
    }

    private func handle(_ m: JSON) {
        guard let t = m["t"]?.string else { return }
        switch t {
        case "error":
            busy = false
            status = .error(m["msg"]?.string ?? "The server refused the connection")
        case "batch", "changes":
            apply(m)
            if let r = m["rev"]?.double { library.setSyncRev(r) }
        case "welcome":
            if let r = m["rev"]?.double { library.setSyncRev(r) }
            if !library.state.syncedOnce { library.queueEverything(except: received); library.markSyncedOnce() }
            status = .ok
            requestWanted()
            onCaughtUp?()
            push()
        case "ack":
            busy = false; busySince = nil
            // looked at first: confirming clears what tells a conflict from an ordinary newer copy
            var theirs: [String: Double] = [:], unsaved: Set<String> = []
            for raw in m["newer"]?["docs"]?.array ?? [] {
                guard let d = Doc.from(raw) else { continue }
                theirs[d.id] = d.updatedAt
                // (a copy that could not be saved, a full disk: ours stays unsent rather than being replaced)
                if library.isConflict(d), !keepBoth(d) { unsaved.insert(d.id) }
                // put together with theirs: not sent yet
                if joinLife(d) { unsaved.insert(d.id) }
            }
            acknowledge(m["done"], theirs: theirs, except: unsaved)
            if let newer = m["newer"] { apply(newer) }
            if let r = m["rev"]?.double { library.setSyncRev(r) }
            // a server that could store none of it is not asked again at once (the app tries later)
            let stored = ["items", "docs", "files"].contains { !(m["done"]?[$0]?.array ?? []).isEmpty }
            if library.hasPending && stored { push(resting: true) } else if status == .syncing { status = .ok }
            onAcknowledged?()
        case "file":
            saveFile(m)
        default:
            break
        }
    }

    // MARK: sending our changes

    /// Send the next group of pending changes, if the connection is ready and nothing is on its way.
    /// Pages and files are read and turned into text on `encodeQueue` when there is one: a busy page or a PDF
    /// is a lot of work, and the screen keeps going meanwhile.
    /// `resting`: pages you are writing on right now wait (see `rest`).
    public func push(resting: Bool = false) {
        guard !busy, transport != nil else { return }
        switch status {
        case .ok, .syncing: break
        default: return
        }
        var items: [JSON] = []
        for id in library.pendingItems.sorted().prefix(300) {
            if let it = library.items[id] {
                items.append(it.json); sent["items:" + id] = it.updatedAt
            } else {
                library.clearPending(.items, id)
            }
        }
        let still = nowMillis() - rest
        let docIds = library.pendingDocs.sorted().filter { !resting || rest <= 0 || (library.docStamp($0) ?? 0) <= still }
        let fileIds = Array(library.pendingFiles.sorted().prefix(2))
        if items.isEmpty && docIds.isEmpty && fileIds.isEmpty {
            if status == .syncing { status = .ok }
            return
        }
        busy = true; busySince = Date()
        status = .syncing

        // pages open here are taken from memory (the newest copy); the rest are read from their files
        var cached: [String: Doc] = [:]
        for id in docIds { if let d = library.cachedDoc(id) { cached[id] = d } }
        let store = library.store, maxDocs = maxDocsPerPush
        let make: () -> Outgoing = {
            var out = Outgoing()
            var docs: [Data] = [], files: [JSON] = []
            var weight = 0
            for id in docIds {
                guard let d = cached[id] ?? store.loadDoc(id: id) else { out.missingDocs.append(id); continue }
                guard let text = try? store.text.data(d) else { continue }
                docs.append(text); out.docs.append((id, d.updatedAt))
                weight += d.strokes.count + d.blocks.count
                if docs.count >= maxDocs || weight > 4000 { break }
            }
            for id in fileIds {
                guard let meta = store.fileMeta(id: id), let url = store.fileURL(id: id),
                      let bytes = try? Data(contentsOf: url) else { out.missingFiles.append(id); continue }
                files.append(.object(["id": .string(id), "name": .string(meta.name), "type": .string(meta.type),
                                      "data": .string(bytes.base64EncodedString())]))
            }
            if !(items.isEmpty && docs.isEmpty && files.isEmpty) {
                // (the pages are text already: put together as it is)
                if let i = try? JSON.array(items).data(), let f = try? JSON.array(files).data() {
                    var m = Data(#"{"t":"push","items":"#.utf8)
                    m.append(i)
                    m.append(contentsOf: #","docs":["#.utf8)
                    for (n, d) in docs.enumerated() {
                        if n > 0 { m.append(UInt8(ascii: ",")) }
                        m.append(d)
                    }
                    m.append(contentsOf: #"],"files":"#.utf8)
                    m.append(f)
                    m.append(UInt8(ascii: "}"))
                    out.text = String(data: m, encoding: .utf8)
                }
            }
            return out
        }
        let conn = connection
        let finish: (Outgoing) -> Void = { [weak self] out in
            // made for a connection that has closed since: not sent on the next one
            guard let self, self.connection == conn else { return }
            for id in out.missingDocs { self.library.clearPending(.docs, id) }
            for id in out.missingFiles { self.library.clearPending(.files, id) }
            for (id, at) in out.docs { self.sent["docs:" + id] = at }
            guard let text = out.text, let transport = self.transport else {
                self.busy = false; self.busySince = nil
                if self.status == .syncing { self.status = .ok }
                return
            }
            transport.send(text)
        }
        if let q = encodeQueue {
            q.async {
                let out = make()
                DispatchQueue.main.async { finish(out) }
            }
        } else {
            finish(make())
        }
    }

    /// A push made ready to send.
    private struct Outgoing {
        var text: String?
        /// pages in it and the copy sent (`updatedAt`)
        var docs: [(String, Double)] = []
        var missingDocs: [String] = []
        var missingFiles: [String] = []
    }

    // MARK: private

    private func send(_ m: JSON) {
        guard let transport else { return }
        if let q = encodeQueue {
            let conn = connection
            q.async { [weak self, weak transport] in
                guard let d = try? m.data(), let s = String(data: d, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    // a message made for a connection that has closed since is not sent on the next one
                    guard let self, self.connection == conn else { return }
                    transport?.send(s)
                }
            }
            return
        }
        guard let d = try? m.data(), let s = String(data: d, encoding: .utf8) else { return }
        transport.send(s)
    }

    private func acknowledge(_ done: JSON?, theirs: [String: Double], except: Set<String>) {
        guard let done else { return }
        for id in done["items"]?.array?.compactMap(\.string) ?? [] {
            let sentAt = sent.removeValue(forKey: "items:" + id)
            let now = library.items[id]?.updatedAt
            // cleared only if it did not change again while it was on its way
            if sentAt == nil || now == nil || now == sentAt { library.clearPending(.items, id) }
        }
        for id in done["docs"]?.array?.compactMap(\.string) ?? [] {
            let sentAt = sent.removeValue(forKey: "docs:" + id)
            if except.contains(id) { continue }
            // nil: the page has not changed since the app started, so what was sent is what is here
            // (asked without reading the page from disk)
            let now = library.docStamp(id)
            if sentAt == nil || now == nil || now == sentAt { library.clearPending(.docs, id) }
            else if let have = theirs[id] ?? sentAt { library.confirmed(doc: id, at: have) }
        }
        for id in done["files"]?.array?.compactMap(\.string) ?? [] {
            library.clearPending(.files, id)
        }
    }

    /// Save what the server sent, newest copy wins; our own unsent changes are never overwritten.
    private func apply(_ m: JSON) {
        var changed = false
        for raw in m["items"]?.array ?? [] {
            guard let it = Item.from(raw), !library.isPending(.items, it.id) else { continue }
            received.insert("items:" + it.id)
            if (try? library.merge(it)) == true { changed = true }
        }
        for raw in m["docs"]?.array ?? [] {
            guard let d = Doc.from(raw) else { continue }
            if library.isConflict(d) { keepBoth(d); continue }
            if joinLife(d) { continue }
            guard !library.isPending(.docs, d.id) else { continue }
            received.insert("docs:" + d.id)
            if (try? library.merge(d)) == true { changed = true }
        }
        // remembered before the server's number is (the server names each file only once), and asked for
        let files = (m["files"]?.array ?? []).compactMap { $0["id"]?.string }
        library.want(files: files)
        files.forEach(request)
        if changed { onLibraryChange?() }
    }

    @discardableResult
    private func keepBoth(_ d: Doc) -> Bool {
        let theirsWon = try? library.keepBoth(d)
        if theirsWon == true { received.insert("docs:" + d.id) }
        onLibraryChange?()
        return theirsWon != nil
    }

    private func joinLife(_ d: Doc) -> Bool {
        guard (try? library.joinLife(d)) == true else { return false }
        onLibraryChange?()
        return true
    }

    /// Files that pages need and that are not here: remembered, and asked for if the server can be reached.
    public func want(files: some Sequence<String>) {
        let ids = Array(files)
        library.want(files: ids)
        if status == .ok || status == .syncing { ids.forEach(request) }
    }

    private func requestWanted() { library.wantedFiles.sorted().forEach(request) }

    /// Ask for a file, once in a connection: a server that does not have it says nothing.
    private func request(_ id: String) {
        guard isSafeId(id), !library.store.hasFile(id: id), requestedFiles.insert(id).inserted else { return }
        send(.object(["t": "getfile", "id": .string(id)]))
    }

    private func saveFile(_ m: JSON) {
        guard let id = m["id"]?.string, isSafeId(id), let b64 = m["data"]?.string,
              let bytes = Data(base64Encoded: b64) else { return }
        let meta = FileMeta(id: id, name: m["name"]?.string ?? "file.pdf", type: m["type"]?.string ?? "application/pdf", size: bytes.count)
        received.insert("files:" + id)
        if (try? library.storeIncomingFile(meta, bytes: bytes)) != nil { onLibraryChange?() }
    }
}
