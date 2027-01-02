import Foundation

/// The journal is ordinary pages: bag `life-bag` › book `life-journal` › a section for each year › a page for each day.
public enum LifeJournal {
    public static let bag = "life-bag", book = "life-journal"
    /// The bag and its book belong to the app: not moved, renamed or deleted like others.
    public static func isFixed(_ id: String) -> Bool { id == bag || id == book }
    public static func year(_ date: String) -> String { "life-y-" + date.prefix(4) }
    public static func page(_ date: String) -> String { "life-j-" + date }
    /// The day of a page; nil for any other page.
    public static func date(_ page: String) -> String? {
        guard page.hasPrefix("life-j-") else { return nil }
        let d = String(page.dropFirst(7))
        return LifeDate.isDate(d) ? d : nil
    }
    /// "Saturday, 2 January 2027", in every language of the device
    public static func title(_ date: String) -> String {
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let p = date.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return date }
        return "\(days[LifeDate.weekday(date) - 1]), \(p[2]) \(months[p[1] - 1]) \(p[0])"
    }
    static let paper: [String: JSON] = ["rule": "lines-college", "color": "blue", "a4": true, "orient": "p", "margin": true, "bg": .null]
}

extension Library {
    /// The page of a day; what is missing of it is made, and what was deleted comes back. Returns its id.
    @discardableResult
    public func openJournal(_ date: String) throws -> String {
        func there(_ id: String, _ type: ItemType, _ parent: String?, _ title: String, _ order: Double, _ color: String? = nil) throws {
            if let it = items[id] { if it.deleted { try restore(id) }; return }
            var it = Item(type: type, parentId: parent, title: title, order: order, device: device)
            it.raw["id"] = .string(id)
            if let color { it.color = color }
            try update(it)
        }
        let id = LifeJournal.page(date), year = LifeJournal.year(date)
        try there(LifeJournal.bag, .bag, nil, "Life", -1, "#d4a72c")
        try there(LifeJournal.book, .book, LifeJournal.bag, "Memories", 1, "#e46fb4")
        try there(year, .section, LifeJournal.book, String(date.prefix(4)), -(Double(date.prefix(4)) ?? 0))
        // (the content first: a page never stands there without one)
        if doc(id) == nil, !store.hasDoc(id: id) {
            var d = Doc(id: id, device: device)
            d.raw["paper"] = .object(LifeJournal.paper)
            try saveLocal(d)
        }
        try there(id, .page, year, LifeJournal.title(date), -Double(2440588 + LifeDate.number(date)))
        return id
    }
}
