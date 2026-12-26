import Foundation

/// Where something dragged in the lists goes: beside another item or into it.
public struct TreeDrop: Equatable, Sendable {
    public enum Side: Sendable { case before, after, inside }
    public var id: String
    public var side: Side
    public init(id: String, side: Side) { self.id = id; self.side = side }
}

extension Library {
    /// What may lie in what: bags hold groups and books, groups books, books sections, sections pages (nil = the list of bags).
    public static func holds(_ parent: ItemType?, _ child: ItemType) -> Bool {
        switch parent {
        case nil: return child == .bag
        case .bag?: return child == .group || child == .book
        case .group?: return child == .book
        case .book?: return child == .section
        case .section?: return child == .page
        case .page?: return false
        }
    }

    private func holds(under parentId: String?, _ child: ItemType) -> Bool {
        guard let p = parentId else { return child == .bag }
        guard let t = items[p]?.type else { return false }
        return Self.holds(t, child)
    }

    /// `id` is held over the row of `target`, `part` of the way down it (0 its top, 1 its bottom). nil: it can't go there.
    public func drop(_ id: String, over target: String, part: Double) -> TreeDrop? {
        guard id != target, let t = items[id]?.type, let over = items[target], let kind = over.type else { return nil }
        let beside = holds(under: over.parentId, t), into = Self.holds(kind, t)
        if into && beside { // a book over a group: next to it at the edges, else into it
            if part < 0.25 { return TreeDrop(id: target, side: .before) }
            // under an open group come its books, so its lower edge is still the group
            let open = !over.collapsed && !children(of: target).isEmpty
            return TreeDrop(id: target, side: part > 0.75 && !open ? .after : .inside)
        }
        if into { return TreeDrop(id: target, side: .inside) }
        if beside { return TreeDrop(id: target, side: part < 0.5 ? .before : .after) }
        // a section over the pages of another one, a group over the books in another one: after that one
        if (t == .section && kind == .page) || (t == .group && kind == .book), let p = over.parentId, p != id {
            return holds(under: items[p]?.parentId, t) ? TreeDrop(id: p, side: .after) : nil
        }
        return nil
    }

    /// `id` is held over the empty place under the list of `parentId` (nil = the bags): it goes to the end.
    public func dropAtEnd(_ id: String, of parentId: String?) -> TreeDrop? {
        guard let t = items[id]?.type else { return nil }
        let last = children(of: parentId).last
        if holds(under: parentId, t) {
            if let last { return last.id == id ? nil : TreeDrop(id: last.id, side: .after) }
            return parentId.map { TreeDrop(id: $0, side: .inside) }
        }
        // a page under the last section's pages
        guard t == .page, let last, last.type == .section else { return nil }
        guard !last.collapsed, let page = children(of: last.id).last else { return TreeDrop(id: last.id, side: .inside) }
        return page.id == id ? nil : TreeDrop(id: page.id, side: .after)
    }

    /// Put `id` there. Nothing is saved when it is there already.
    public func place(_ id: String, _ to: TreeDrop) throws {
        guard let it = items[id], let t = it.type, let target = items[to.id], !isInside(to.id, id) else { return }
        let parent = to.side == .inside ? target.id : target.parentId
        guard holds(under: parent, t) else { return }
        let all = children(of: parent), rest = all.filter { $0.id != id }
        var at = rest.count
        if to.side != .inside {
            guard let i = rest.firstIndex(where: { $0.id == target.id }) else { return }
            at = to.side == .before ? i : i + 1
        } else if target.type == .section || target.type == .group, !target.collapsed {
            at = 0 // right under its name, where you see it
        }
        if let now = all.firstIndex(where: { $0.id == id }), now == at { return }
        try move(id, under: parent, at: at)
    }
}
