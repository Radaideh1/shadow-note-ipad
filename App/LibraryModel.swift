import Foundation
import Observation
import ShadowCore

/// The app's view of the library. Views read from here; every change is saved to files straight away.
@Observable
@MainActor
final class LibraryModel {
    private(set) var library: Library?
    var problem: String?
    /// Bumped after every change so the lists redraw.
    private(set) var revision = 0

    init() {
        do {
            library = Library(store: try FileStore(root: try FileStore.defaultRoot()))
        } catch {
            problem = "Could not open your notes folder: \(error.localizedDescription)"
        }
    }

    func children(of parentId: String?) -> [Item] {
        _ = revision
        return library?.children(of: parentId) ?? []
    }

    func item(_ id: String?) -> Item? {
        _ = revision
        guard let id else { return nil }
        return library?.items[id]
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

    func add(_ type: ItemType, under parentId: String?) {
        guard let library else { return }
        do {
            try library.add(type, under: parentId, title: "New \(type.label.lowercased())")
            revision += 1
        } catch {
            problem = "Could not save: \(error.localizedDescription)"
        }
    }

    func rename(_ id: String, to title: String) {
        change(id) { $0.title = title }
    }

    func delete(_ id: String) {
        change(id) { $0.deleted = true }
    }

    func pageSummary(_ id: String) -> String {
        _ = revision
        guard let doc = library?.store.loadDoc(id: id) else { return "Empty page" }
        let s = doc.strokes.count, t = doc.blocks.count, i = doc.images.count, p = doc.pdfs.count
        return "\(s) ink strokes · \(t) text boxes · \(i) pictures · \(p) PDFs"
    }

    var folderDescription: String { "Files › On My iPad › Shadow Note" }

    private func change(_ id: String, _ edit: (inout Item) -> Void) {
        guard let library, var it = library.items[id] else { return }
        edit(&it)
        do {
            try library.update(it)
            revision += 1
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
