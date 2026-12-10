import Foundation

/// Keeps every record as its own small file, in a folder you can see in the Files app:
///
///     Shadow Note/items/<id>.json   Shadow Note/docs/<id>.json
///     Shadow Note/files/<id>.bin    Shadow Note/files/<id>.json
///     Shadow Note/state.json
///
/// Writes are atomic (a new file replaces the old one in one step), so a crash or a dead battery
/// never leaves half a page behind. A file that cannot be read is skipped, never fatal.
public final class FileStore: @unchecked Sendable {
    public let root: URL
    private let fm = FileManager.default
    private let lock = NSLock()

    public struct State: Codable, Equatable, Sendable {
        public var device: String
        /// the last server revision this iPad has seen
        public var syncRev: Double
        /// changes made here that the server has not confirmed yet (kept across restarts)
        public var pendingItems: [String]
        public var pendingDocs: [String]
        public var pendingFiles: [String]
        /// set after the first full exchange with the server
        public var syncedOnce: Bool

        public init(device: String, syncRev: Double) {
            self.device = device; self.syncRev = syncRev
            pendingItems = []; pendingDocs = []; pendingFiles = []; syncedOnce = false
        }

        enum CodingKeys: String, CodingKey { case device, syncRev, pendingItems, pendingDocs, pendingFiles, syncedOnce }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            device = try c.decode(String.self, forKey: .device)
            syncRev = try c.decodeIfPresent(Double.self, forKey: .syncRev) ?? 0
            pendingItems = try c.decodeIfPresent([String].self, forKey: .pendingItems) ?? []
            pendingDocs = try c.decodeIfPresent([String].self, forKey: .pendingDocs) ?? []
            pendingFiles = try c.decodeIfPresent([String].self, forKey: .pendingFiles) ?? []
            syncedOnce = try c.decodeIfPresent(Bool.self, forKey: .syncedOnce) ?? false
        }
    }

    public init(root: URL) throws {
        self.root = root
        for sub in ["", "items", "docs", "files"] {
            try fm.createDirectory(at: root.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    /// The folder inside the app's Documents, which the Files app shows as "On My iPad › Shadow Note".
    public static func defaultRoot() throws -> URL {
        let docs = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return docs.appendingPathComponent("Shadow Note", isDirectory: true)
    }

    // MARK: state

    public func loadState() -> State {
        let url = root.appendingPathComponent("state.json")
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(State.self, from: d) { return s }
        let s = State(device: "ipad-" + newId(), syncRev: 0)
        try? saveState(s)
        return s
    }

    public func saveState(_ s: State) throws {
        try write(JSONEncoder().encode(s), to: root.appendingPathComponent("state.json"))
    }

    // MARK: items

    public func loadItems() -> [Item] {
        readAll(in: "items").compactMap(Item.from)
    }

    public func save(_ item: Item) throws {
        guard isSafeId(item.id) else { throw StoreError.badId(item.id) }
        try write(item.json.data(), to: url("items", item.id, "json"))
    }

    // MARK: docs

    public func loadDoc(id: String) -> Doc? {
        guard isSafeId(id), let d = try? Data(contentsOf: url("docs", id, "json")), let j = try? JSON.parse(d) else { return nil }
        return Doc.from(j)
    }

    public func docIds() -> [String] {
        ids(in: "docs", ext: "json")
    }

    public func save(_ doc: Doc) throws {
        guard isSafeId(doc.id) else { throw StoreError.badId(doc.id) }
        try write(doc.json.data(), to: url("docs", doc.id, "json"))
    }

    // MARK: files

    public func fileIds() -> [String] {
        ids(in: "files", ext: "bin")
    }

    public func hasFile(id: String) -> Bool {
        isSafeId(id) && fm.fileExists(atPath: url("files", id, "bin").path)
    }

    public func fileURL(id: String) -> URL? {
        hasFile(id: id) ? url("files", id, "bin") : nil
    }

    public func fileMeta(id: String) -> FileMeta? {
        guard isSafeId(id), let d = try? Data(contentsOf: url("files", id, "json")) else { return nil }
        return try? JSONDecoder().decode(FileMeta.self, from: d)
    }

    public func saveFile(_ meta: FileMeta, bytes: Data) throws {
        guard isSafeId(meta.id) else { throw StoreError.badId(meta.id) }
        try write(bytes, to: url("files", meta.id, "bin"))
        try write(JSONEncoder().encode(meta), to: url("files", meta.id, "json"))
    }

    // MARK: helpers

    public enum StoreError: Error, Equatable { case badId(String) }

    private func url(_ sub: String, _ id: String, _ ext: String) -> URL {
        root.appendingPathComponent(sub, isDirectory: true).appendingPathComponent("\(id).\(ext)")
    }

    private func write(_ data: Data, to url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        try data.write(to: url, options: [.atomic])
    }

    private func ids(in sub: String, ext: String) -> [String] {
        let dir = root.appendingPathComponent(sub, isDirectory: true)
        let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".\(ext)") }.map { String($0.dropLast(ext.count + 1)) }.filter(isSafeId)
    }

    private func readAll(in sub: String) -> [JSON] {
        ids(in: sub, ext: "json").compactMap { id in
            guard let d = try? Data(contentsOf: url(sub, id, "json")) else { return nil }
            return try? JSON.parse(d)
        }
    }
}
