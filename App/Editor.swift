import Foundation
import UIKit
import SwiftUI
import Observation
import ShadowCore

/// One pen or highlighter in your set.
struct PenDef: Codable, Equatable, Identifiable {
    var id: String
    var highlighter: Bool
    /// `#rrggbb` or `auto` (the paper's ink colour)
    var color: String
    var width: Double

    static let defaults: [PenDef] = [
        PenDef(id: "p1", highlighter: false, color: "auto", width: 2),
        PenDef(id: "p2", highlighter: false, color: "#e5534b", width: 2),
        PenDef(id: "p3", highlighter: false, color: "#4f8ff7", width: 2),
        PenDef(id: "p4", highlighter: false, color: "#3fbf7f", width: 3.5),
        PenDef(id: "h1", highlighter: true, color: "#ffe14d", width: 18),
        PenDef(id: "h2", highlighter: true, color: "#7dff9a", width: 18),
    ]
}

enum PenTool: Equatable {
    /// type: the hand that chooses, moves and types in pictures, templates, text and links (the pens leave them alone)
    case ink(String), eraser, lasso, shape, type
}

/// What the Home tab does to the text box you are typing in.
enum TextCommand: Equatable {
    case bold, italic, underline, strike
    case family(String), size(Double)
    /// nil = the page's own ink colour
    case color(String?)
    /// nil = no highlight
    case highlight(String?)
    case bullets, numbers, indent, outdent
    /// `div h1 h2 h3 pre blockquote`
    case paragraph(String)
    case todo
    /// `auto rtl ltr`
    case direction(String)
    case clear
    case copyLink
    /// `left center right`; nil: by the direction
    case align(String?)
    case grow(Int)
    /// copy how the text looks, and give that look to other text
    case copyStyle, pasteStyle
    case table(HTMLTable.Command)
    case deleteTable
    case select(TableSelection)
}

enum TableSelection { case table, row, column, cell }

/// The table the cursor is in, for the Table tab.
struct TableState: Equatable {
    var rtl = false, plain = false, head = false
    /// the chosen cell is a joined one; several cells are chosen
    var joined = false, several = false
    var shade: String?
}

/// The equation window: a new formula, or the one you tapped.
struct EquationEdit: Identifiable {
    let id = UUID()
    var tex = ""
    var own = false
    var isNew = true
}

/// How the text under the cursor looks, for the Home tab.
struct TextState: Equatable {
    var editing = false
    var bold = false, italic = false, underline = false, strike = false
    var family = RichText.defaultFamily
    var size = RichText.defaultSize
    var paragraph = "div"
    var direction = "auto"
    var color: String?
    var highlight: String?
    var align: String?
    var table: TableState?
}

/// The state the ribbon and the page share: tools, toggles, zoom and the page's paper.
@Observable
@MainActor
final class Editor {
    var tool: PenTool = .ink("p1")
    private(set) var pens: [PenDef]
    /// the pen shapes are drawn with, and the one to return to after the eraser
    private(set) var lastInk = "p1"
    private(set) var pointEraser = false
    private(set) var scribble = true
    private(set) var shape: InkShapes.Shape = .line
    var fingerDraws = false
    var ruler = false
    var reading = false
    /// shown in the View tab
    var zoomPercent = 100
    /// the open page's paper settings
    var paper: [String: JSON] = [:]
    /// The page the ribbon works on: the one you touched last (with two pages side by side).
    @ObservationIgnored weak var host: PageCanvasHost?
    /// open a page (and line) a link pin points to; set by the main view
    @ObservationIgnored var openLink: ((String, String) -> Void)?
    /// a page's title, for the link to it; set by the main view
    @ObservationIgnored var linkLabel: ((String) -> String)?
    @ObservationIgnored private let hosts = NSHashTable<PageCanvasHost>.weakObjects()
    /// 0 = left (or the only page), 1 = right
    private(set) var activeSide = 0
    /// a short message shown at the bottom for a moment ("Template removed")
    var notice: String?
    /// the text box you are typing in (for the Home tab)
    var text = TextState()
    /// the look was copied with the brush: the next text you select gets it
    var painting = false
    /// the equation window is open
    var equation: EquationEdit?
    /// counts up when a table was put in: the ribbon goes to the Table tab
    private(set) var tableMade = 0

    func register(_ h: PageCanvasHost) {
        hosts.add(h)
        // a new page on the side that was active (or the first page) takes over
        if host == nil || host === h || host?.side == h.side { host = h; activeSide = h.side }
    }

    func activate(_ h: PageCanvasHost) {
        guard host !== h else { return }
        host = h
        activeSide = h.side
        h.showStateInEditor()
    }

    func unregister(_ h: PageCanvasHost) {
        hosts.remove(h)
        guard host === h else { return }
        host = hosts.allObjects.first
        activeSide = host?.side ?? 0
        host?.showStateInEditor()
    }

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "pens"), let list = try? JSONDecoder().decode([PenDef].self, from: data), !list.isEmpty {
            // pens kept from before get the closest of the fixed sizes (they were counted differently then)
            pens = d.integer(forKey: "pens.sizes") >= 6 ? list : list.map { (p: PenDef) -> PenDef in
                var q = p
                let old: [Double] = [1.5, 3, 5, 8, 12]
                if !p.highlighter {
                    let i = old.indices.min { abs(old[$0] - p.width) < abs(old[$1] - p.width) } ?? 1
                    q.width = PenSizes.pen[i + 1]
                } else { q.width = PenSizes.nearest(p.width, in: PenSizes.highlighter) }
                return q
            }
        } else {
            pens = PenDef.defaults
        }
        d.set(6, forKey: "pens.sizes")
        if let data = try? JSONEncoder().encode(pens) { d.set(data, forKey: "pens") }
        pointEraser = d.bool(forKey: "eraser.point")
        scribble = d.object(forKey: "eraser.scribble") as? Bool ?? true
        shape = InkShapes.Shape(rawValue: d.string(forKey: "shape") ?? "") ?? .line
        let last = d.string(forKey: "pen.last") ?? "p1"
        lastInk = pens.contains { $0.id == last } ? last : pens[0].id
        tool = .ink(lastInk)
    }

    // MARK: pens

    func pen(_ id: String) -> PenDef? { pens.first { $0.id == id } }

    /// The pen in use (also for shapes).
    var currentPen: PenDef { pen(lastInk) ?? pens.first ?? PenDef.defaults[0] }

    /// "Pen 2", "Highlighter 1"…
    func name(of p: PenDef) -> String {
        let same = pens.filter { $0.highlighter == p.highlighter }
        let n = (same.firstIndex(of: p) ?? 0) + 1
        return p.highlighter ? "Highlighter \(n)" : "Pen \(n)"
    }

    func select(_ t: PenTool) {
        // with ink chosen by the lasso, a pen gives it its colour (like OneNote); when it has that colour already,
        // the pen is taken to write
        if case .ink(let id) = t, let p = pen(id), host?.hasInkSelection == true, host?.restyleInk(color: p.color) == true { return }
        tool = t
        if case .ink(let id) = t { lastInk = id; UserDefaults.standard.set(id, forKey: "pen.last") }
    }

    /// From the tool wheel: in Shape a pen only changes the shape's colour.
    func pickFromWheel(_ t: PenTool) {
        if tool == .shape, case .ink(let id) = t {
            lastInk = id
            UserDefaults.standard.set(id, forKey: "pen.last")
            return
        }
        select(t)
    }

    /// A thickness from the wheel (its place in `PenSizes`): for the chosen ink, or for the pen picked with it.
    func setSize(_ i: Int, pen id: String?) {
        if id == nil, host?.hasInkSelection == true { _ = host?.restyleInk(size: i); return }
        guard var p = pen(id ?? lastInk) else { return }
        p.width = PenSizes.of(highlighter: p.highlighter)[i]
        update(p)
    }

    @discardableResult
    func addPen(highlighter: Bool) -> String {
        let base = highlighter ? PenDef(id: "", highlighter: true, color: "#ffa94d", width: 18)
                               : PenDef(id: "", highlighter: false, color: "#986ee2", width: 2)
        var p = base
        p.id = (highlighter ? "h" : "p") + newId()
        pens.append(p)
        savePens()
        select(.ink(p.id))
        return p.id
    }

    func update(_ p: PenDef) {
        guard let i = pens.firstIndex(where: { $0.id == p.id }) else { return }
        pens[i] = p
        savePens()
    }

    func deletePen(_ id: String) {
        guard pens.count > 1, let i = pens.firstIndex(where: { $0.id == id }) else { return }
        pens.remove(at: i)
        savePens()
        if lastInk == id { lastInk = pens[min(i, pens.count - 1)].id }
        if tool == .ink(id) { select(.ink(lastInk)) }
    }

    /// Dragging in the toolbar; `savePens` when it is let go.
    func movePen(_ id: String, to place: Int) {
        guard let from = pens.firstIndex(where: { $0.id == id }), pens.indices.contains(place), from != place else { return }
        let p = pens.remove(at: from)
        pens.insert(p, at: place)
    }

    /// when the last drag of a pen ended (lifting the finger then is not a tap on the pen)
    @ObservationIgnored var penMoveEnds = Date.distantPast

    func resetPens() {
        pens = PenDef.defaults
        savePens()
        select(.ink(pens[0].id))
    }

    func savePens() {
        if let data = try? JSONEncoder().encode(pens) { UserDefaults.standard.set(data, forKey: "pens") }
    }

    // MARK: eraser and shapes

    func setPointEraser(_ on: Bool) { pointEraser = on; UserDefaults.standard.set(on, forKey: "eraser.point") }
    func setScribble(_ on: Bool) { scribble = on; UserDefaults.standard.set(on, forKey: "eraser.scribble") }
    func setShape(_ s: InkShapes.Shape) { shape = s; UserDefaults.standard.set(s.rawValue, forKey: "shape"); select(.shape) }
    func eraseAll() { host?.eraseAll() }

    // MARK: page

    func undo() { host?.undo() }
    func redo() { host?.redo() }
    func zoom(by factor: CGFloat) { host?.zoom(by: factor) }
    func fit() { host?.fitWidth() }
    func setPaper(_ key: String, _ value: JSON) { host?.setPaper(key, value) }
    func insertPicture(_ data: Data) { host?.insertPicture(data) }
    func insertTemplate(src: String, w: Double, h: Double, keep: Bool) { host?.insertTemplate(src: src, w: w, h: h, keep: keep) }
    /// "New from the page": draw a box around writing to keep it as a template
    func startTemplatePick() { host?.startTemplatePick() }
    func export(options: PageExporter.Options, title: String, progress: (Int, Int) -> Void) async -> (url: URL?, cells: [ExportCell]) {
        guard let host else { return (nil, []) }
        return await host.makeExport(options: options, title: title, progress: progress)
    }
    func insertPDF(fileId: String, name: String, pages: [[Double]]) { host?.insertPDF(fileId: fileId, name: name, pages: pages) }

    // MARK: text

    func format(_ c: TextCommand) {
        guard let host else { return }
        host.format(c)
    }
    /// The brush on Home: copies the look of the selected text (or the letter before the cursor), then waits for the text to give it to.
    func paint() {
        if painting { painting = false; return }
        guard text.editing else { notice = "Tap a text box first — or Insert › Text box"; return }
        host?.format(.copyStyle)
        painting = true
        notice = "Now select the text that should look the same"
    }
    func insertTable(rows: Int, cols: Int) {
        select(.type)
        host?.insertTable(rows: rows, cols: cols)
        tableMade += 1
    }
    /// Insert › Equation, Alt+=: a new formula, or the one at the cursor
    func openEquation() { select(.type); equation = host?.formulaAtCursor() ?? EquationEdit() }
    func putEquation(_ e: EquationEdit) { host?.putEquation(e) }
    /// Ctrl+Shift on a keyboard: the lines you are in, or the next text box
    func setDirection(rtl: Bool) { host?.setDirection(rtl ? "rtl" : "ltr") }
    func insertTextBox() { select(.type); host?.insertTextBox(html: nil) }
    /// today's date and time, in the box you are typing in or in a new one
    func insertDate() {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .short
        host?.insertText(f.string(from: Date()))
    }
    /// a link to another page or line, copied before (Copy link, on the iPad or the web app)
    func pasteLink(at spot: CGPoint? = nil) {
        guard let s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), s.hasPrefix("nlink:") else {
            notice = "Copy a link first: Home › Copy link, or Insert › Copy page link"
            return
        }
        let parts = s.dropFirst(6).split(separator: "/", maxSplits: 1).map(String.init)
        guard let p = parts.first, p.range(of: "^[\\w-]{1,60}$", options: .regularExpression) != nil else { return }
        let b = parts.count > 1 && parts[1].range(of: "^[\\w-]{1,60}$", options: .regularExpression) != nil ? parts[1] : ""
        select(.type)
        host?.insertPin(page: p, block: b, label: linkLabel?(p) ?? "Page", at: spot)
    }
    func copyPageLink() {
        guard let id = host?.pageId else { return }
        UIPasteboard.general.string = "nlink:\(id)"
        notice = "Page link copied — on any page: Insert › Paste link"
    }
    func endTextEdit() { host?.endTextEdit() }

    var rule: String { paper["rule"]?.string ?? "lines-college" }
    var ruleColor: String { paper["color"]?.string ?? "blue" }
    var a4: Bool { paper["a4"]?.truthy ?? false }
    var landscape: Bool { paper["orient"]?.string == "l" }
    var margin: Bool { paper["margin"]?.bool ?? true }
    var pageColor: String? { paper["bg"]?.string }
}
