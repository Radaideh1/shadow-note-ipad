import Foundation

/// Milliseconds since 1970, the clock every Shadow Note version uses.
public func nowMillis() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

/// A new id in the same style as the web app (letters and digits).
public func newId() -> String {
    let t = String(Int64(nowMillis()), radix: 36).suffix(5)
    let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    let r = String((0..<7).map { _ in chars.randomElement()! })
    return t + r
}

public func isSafeId(_ s: String) -> Bool {
    guard (1...60).contains(s.count) else { return false }
    return s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
}

/// Which of two copies of the same record wins (same rule as the server).
public func isNewer(updatedAt a: Double, dev aDev: String, than b: Double, dev bDev: String) -> Bool {
    a > b || (a == b && aDev > bDev)
}

public enum ItemType: String, CaseIterable, Sendable {
    case bag, group, book, section, page
}

// MARK: - Item

/// One entry of the library tree. All fields live in `raw`, so unknown ones survive a save.
public struct Item: Identifiable, Equatable, Sendable {
    public var raw: [String: JSON]

    public init(raw: [String: JSON]) { self.raw = raw }

    public init(type: ItemType, parentId: String?, title: String = "", order: Double, device: String) {
        let t = nowMillis()
        raw = ["id": .string(newId()), "type": .string(type.rawValue), "parentId": parentId.map(JSON.string) ?? .null,
               "order": .number(order), "title": .string(title), "color": .null, "collapsed": false, "deleted": false,
               "createdAt": .number(t), "updatedAt": .number(t), "dev": .string(device)]
    }

    public var id: String { raw["id"]?.string ?? "" }
    public var type: ItemType? { raw["type"]?.string.flatMap(ItemType.init(rawValue:)) }
    public var isPDF: Bool { raw["kind"]?.string == "pdf" }
    public var updatedAt: Double { raw["updatedAt"]?.double ?? 0 }
    public var createdAt: Double { raw["createdAt"]?.double ?? updatedAt }
    public var dev: String { raw["dev"]?.string ?? "" }

    public var parentId: String? {
        get { raw["parentId"]?.string }
        set { raw["parentId"] = newValue.map(JSON.string) ?? .null }
    }
    public var title: String {
        get { raw["title"]?.string ?? "" }
        set { raw["title"] = .string(String(newValue.prefix(200))) }
    }
    public var order: Double {
        get { raw["order"]?.double ?? 0 }
        set { raw["order"] = .number(newValue) }
    }
    public var color: String? {
        get { raw["color"]?.string }
        set { raw["color"] = newValue.map(JSON.string) ?? .null }
    }
    public var deleted: Bool {
        get { raw["deleted"]?.truthy ?? false }
        set { raw["deleted"] = .bool(newValue) }
    }
    public var collapsed: Bool {
        get { raw["collapsed"]?.truthy ?? false }
        set { raw["collapsed"] = .bool(newValue) }
    }

    /// Stamp a change made on this device.
    public mutating func touch(device: String) {
        raw["updatedAt"] = .number(nowMillis())
        raw["dev"] = .string(device)
    }

    public var json: JSON { .object(raw) }

    public static func from(_ json: JSON) -> Item? {
        guard let o = json.object, let id = o["id"]?.string, isSafeId(id),
              let t = o["type"]?.string, ItemType(rawValue: t) != nil else { return nil }
        return Item(raw: o)
    }
}

// MARK: - Stroke

public struct Stroke: Identifiable, Equatable, Sendable {
    public enum Tool: String, Sendable { case pen, hl }

    public var id: String
    public var tool: Tool
    /// `#rrggbb` or `auto` (the paper's ink colour)
    public var color: String
    public var width: Double
    /// x, y, pressure repeated, in page units
    public var points: [Double]
    public var straight: Bool
    public var noPressure: Bool
    /// fields this version does not know, kept for the next save
    public var extra: [String: JSON]

    public init(id: String = newId(), tool: Tool, color: String, width: Double, points: [Double],
                straight: Bool = false, noPressure: Bool = false, extra: [String: JSON] = [:]) {
        self.id = id; self.tool = tool; self.color = color; self.width = width; self.points = points
        self.straight = straight; self.noPressure = noPressure; self.extra = extra
    }

    public var pointCount: Int { points.count / 3 }

    static let known: Set<String> = ["id", "t", "c", "w", "p", "s", "np"]

    public static func from(_ json: JSON) -> Stroke? {
        guard let o = json.object, let p = o["p"]?.array, p.count >= 3 else { return nil }
        let pts = p.map { $0.double ?? 0 }
        let n = pts.count - pts.count % 3
        return Stroke(id: o["id"]?.string ?? newId(),
                      tool: o["t"]?.string == "hl" ? .hl : .pen,
                      color: o["c"]?.string ?? "auto",
                      width: min(max(o["w"]?.double ?? 2, 0.3), 60),
                      points: Array(pts.prefix(n)),
                      straight: o["s"]?.truthy ?? false,
                      noPressure: o["np"]?.truthy ?? false,
                      extra: o.filter { !known.contains($0.key) })
    }

    public var json: JSON {
        var o = extra
        o["id"] = .string(id)
        o["t"] = .string(tool.rawValue)
        o["c"] = .string(color)
        o["w"] = .number(width)
        o["p"] = .array(points.map { .number($0) })
        if straight { o["s"] = 1 }
        if noPressure { o["np"] = 1 }
        return .object(o)
    }

    /// Bounding box in page units (without the line width).
    public var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var a = Double.infinity, b = Double.infinity, c = -Double.infinity, d = -Double.infinity
        var i = 0
        while i + 1 < points.count { a = min(a, points[i]); c = max(c, points[i]); b = min(b, points[i + 1]); d = max(d, points[i + 1]); i += 3 }
        return (a, b, c, d)
    }
}

// MARK: - Doc

/// The content of one page. Strokes are kept typed for drawing; everything else stays raw.
public struct Doc: Identifiable, Equatable, Sendable {
    public var raw: [String: JSON]
    public var strokes: [Stroke]

    public init(raw: [String: JSON], strokes: [Stroke]) { self.raw = raw; self.strokes = strokes }

    /// A fresh empty page.
    public init(id: String, device: String) {
        raw = ["id": .string(id), "updatedAt": .number(nowMillis()), "dev": .string(device),
               "paper": .object(["rule": "lines-college", "color": "blue", "a4": false, "orient": "p", "margin": true, "bg": .null]),
               "blocks": .array([]), "images": .array([]), "pdfs": .array([])]
        strokes = []
    }

    public var id: String { raw["id"]?.string ?? "" }
    public var updatedAt: Double { raw["updatedAt"]?.double ?? 0 }
    public var dev: String { raw["dev"]?.string ?? "" }
    public var paper: [String: JSON] { raw["paper"]?.object ?? [:] }
    public var blocks: [JSON] { raw["blocks"]?.array ?? [] }
    public var images: [JSON] { raw["images"]?.array ?? [] }
    public var pdfs: [JSON] { raw["pdfs"]?.array ?? [] }

    public mutating func touch(device: String) {
        raw["updatedAt"] = .number(nowMillis())
        raw["dev"] = .string(device)
    }

    public var json: JSON {
        var o = raw
        o["strokes"] = .array(strokes.map(\.json))
        return .object(o)
    }

    public static func from(_ json: JSON) -> Doc? {
        guard var o = json.object, let id = o["id"]?.string, isSafeId(id) else { return nil }
        let st = (o["strokes"]?.array ?? []).compactMap(Stroke.from)
        o.removeValue(forKey: "strokes")
        return Doc(raw: o, strokes: st)
    }
}

// MARK: - File

public struct FileMeta: Identifiable, Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var type: String
    public var size: Int

    public init(id: String, name: String, type: String, size: Int) {
        self.id = id; self.name = name; self.type = type; self.size = size
    }
}
