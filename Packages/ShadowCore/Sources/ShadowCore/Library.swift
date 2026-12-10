import Foundation

/// The library tree in memory, read from and saved to a `FileStore`.
public final class Library: @unchecked Sendable {
    public let store: FileStore
    public private(set) var items: [String: Item] = [:]
    public private(set) var state: FileStore.State

    public init(store: FileStore) {
        self.store = store
        self.state = store.loadState()
        for it in store.loadItems() { items[it.id] = it }
    }

    public var device: String { state.device }

    /// Children of a parent (nil = the bags), not deleted, in order.
    public func children(of parentId: String?) -> [Item] {
        items.values
            .filter { $0.parentId == parentId && !$0.deleted }
            .sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order }
    }

    @discardableResult
    public func add(_ type: ItemType, under parentId: String?, title: String) throws -> Item {
        let last = children(of: parentId).last?.order ?? 0
        let it = Item(type: type, parentId: parentId, title: title, order: last + 1, device: device)
        try save(it)
        if type == .page { try store.save(Doc(id: it.id, device: device)) }
        return it
    }

    /// Save a change made on this iPad.
    public func update(_ item: Item) throws {
        var it = item
        it.touch(device: device)
        try save(it)
    }

    /// Take a copy that came from elsewhere (the server); keeps it only if it is newer.
    @discardableResult
    public func merge(_ incoming: Item) throws -> Bool {
        if let cur = items[incoming.id],
           !isNewer(updatedAt: incoming.updatedAt, dev: incoming.dev, than: cur.updatedAt, dev: cur.dev) { return false }
        try save(incoming)
        return true
    }

    /// Same rule for pages.
    @discardableResult
    public func merge(_ incoming: Doc) throws -> Bool {
        if let cur = store.loadDoc(id: incoming.id),
           !isNewer(updatedAt: incoming.updatedAt, dev: incoming.dev, than: cur.updatedAt, dev: cur.dev) { return false }
        try store.save(incoming)
        return true
    }

    private func save(_ it: Item) throws {
        try store.save(it)
        items[it.id] = it
    }
}
