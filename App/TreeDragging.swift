import SwiftUI
import UIKit
import ShadowCore

/// Hold a bag, group, book, section or page and it lifts; slide it to another place and let go. Let go without
/// sliding and its menu opens. The gesture is our own (the system's drag and its menu get in each other's way).
@Observable
@MainActor
final class TreeDrag {
    /// what is in your hand, where the finger is (in the window), and where it would go if you let go now
    private(set) var held: String?
    private(set) var point = CGPoint.zero
    private(set) var drop: TreeDrop?
    var trace = "" // TRACE
    func note(_ t: String) { if ProcessInfo.processInfo.arguments.contains("-uitest-tree") { trace += t + "; " } } // TRACE
    func state(_ p: CGPoint) -> String { // TRACE
        let ls = scrolls.allObjects.map { "\($0.window != nil) \($0.convert($0.bounds, to: nil).integral)" }.joined(separator: " , ") // TRACE
        let rs = rows.values.prefix(4).map { "\($0.frame.integral)" }.joined(separator: " , ") // TRACE
        return "at \(p) row \(row(at: p)?.id ?? "-") rows \(rows.count) [\(rs)] lists [\(ls)]" // TRACE
    } // TRACE
    /// the row whose menu is open
    var menu: String?

    /// A row on the screen: where it is and what it does. Kept outside the views, so scrolling draws nothing again.
    final class Row {
        let id: String
        /// the empty place under a list
        let isEnd: Bool
        var frame = CGRect.zero
        /// the part at the right with a button of its own
        var button: CGFloat = 0
        var open: (() -> Void)?
        var find: ((String, Double) -> TreeDrop?)?
        var put: ((String, TreeDrop) -> Void)?
        init(_ id: String, isEnd: Bool = false) { self.id = id; self.isEnd = isEnd }
    }

    @ObservationIgnored private var rows: [String: Row] = [:]
    @ObservationIgnored private let scrolls = NSHashTable<UIScrollView>.weakObjects()
    @ObservationIgnored private var start = CGPoint.zero
    @ObservationIgnored private var moved = false
    @ObservationIgnored private var over = ""
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var roll: Task<Void, Never>?
    @ObservationIgnored private var ended = Date.distantPast

    func show(_ r: Row) { rows[r.id] = r }
    func hide(_ r: Row) { if rows[r.id] === r { rows[r.id] = nil } }
    func add(_ s: UIScrollView) { scrolls.add(s) }

    /// A tap on a row (not the end of a hold, which some rows see as a tap too).
    func tap(_ f: () -> Void) { if held == nil, menu == nil, Date().timeIntervalSince(ended) > 0.35 { f() } }

    private func list(at p: CGPoint) -> UIScrollView? {
        scrolls.allObjects.first { $0.window != nil && $0.convert($0.bounds, to: nil).contains(p) }
    }
    private func row(at p: CGPoint) -> Row? {
        // (rows scrolled out of their list are still there, under its head)
        guard list(at: p) != nil else { return nil }
        return rows.values.first { $0.frame.contains(p) }
    }

    /// The press was long enough. False: there is nothing to lift here.
    func lift(at p: CGPoint) -> Bool {
        guard held == nil, let r = row(at: p), !r.isEnd, p.x < r.frame.maxX - r.button else { return false }
        note("lifted") // TRACE
        start = p
        point = p
        moved = false
        withAnimation(.snappy(duration: 0.18)) { held = r.id }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return true
    }

    func slide(to p: CGPoint) {
        guard held != nil else { return }
        if !moved, hypot(p.x - start.x, p.y - start.y) < 9 { return }
        moved = true
        point = p
        look()
        rollIfNeeded()
    }

    func letGo(cancelled: Bool) {
        guard let id = held else { return }
        if moved { look() }
        let to = drop, r = rows[over]
        let stayed = !moved
        note("let go cancelled \(cancelled) moved \(moved) at \(point) over \(over) to \(String(describing: to))") // TRACE
        waiting?.cancel()
        roll?.cancel()
        roll = nil
        over = ""
        ended = Date()
        withAnimation(.snappy(duration: 0.25)) {
            held = nil
            drop = nil
            if !cancelled, !stayed, let to { r?.put?(id, to) }
        }
        if !cancelled, stayed { menu = id }
    }

    /// The menu with a mouse or trackpad.
    func secondClick(at p: CGPoint) { if held == nil, let r = row(at: p), !r.isEnd { menu = r.id } }

    /// What the finger is over now.
    private func look() {
        guard let held else { return }
        let r = row(at: point)
        let d = r.flatMap { r in r.find?(held, Double((point.y - r.frame.minY) / max(r.frame.height, 1))) }
        if d != drop { drop = d }
        let id = r?.id ?? ""
        guard id != over else { return }
        over = id
        waiting?.cancel()
        // resting on a closed section opens it, on another book or bag shows what is in it
        guard id != held, let open = r?.open else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let self, self.held != nil, self.over == id else { return }
            withAnimation(.snappy) { open() }
        }
    }

    // MARK: near the top or bottom edge the list scrolls by itself

    private func step() -> (UIScrollView, CGFloat)? {
        guard let s = list(at: point) else { return nil }
        let f = s.convert(s.bounds, to: nil), zone: CGFloat = 56
        let up = f.minY + zone - point.y, down = point.y - (f.maxY - zone)
        let v = down > 0 ? min(down / zone, 1) * 9 : up > 0 ? -min(up / zone, 1) * 9 : 0
        let y = min(max(0, s.contentOffset.y + v), max(0, s.contentSize.height - s.bounds.height))
        return y == s.contentOffset.y ? nil : (s, y)
    }

    private func rollIfNeeded() {
        guard roll == nil, step() != nil else { return }
        roll = Task { [weak self] in
            while !Task.isCancelled, let self, self.held != nil, let (s, y) = self.step() {
                s.contentOffset.y = y
                self.look()
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            if !Task.isCancelled { self?.roll = nil }
        }
    }
}

// MARK: - rows

private struct Movable: ViewModifier {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let item: Item
    let gap: CGFloat
    let radius: CGFloat
    let open: (() -> Void)?
    @State private var row: TreeDrag.Row

    init(item: Item, gap: CGFloat, radius: CGFloat, open: (() -> Void)?) {
        self.item = item
        self.gap = gap
        self.radius = radius
        self.open = open
        _row = State(initialValue: TreeDrag.Row(item.id))
    }

    func body(content: Content) -> some View {
        let _ = connect()
        content
            .opacity(ui.drag.held == item.id ? 0.35 : 1)
            .overlay {
                if ui.drag.drop == TreeDrop(id: item.id, side: .inside) || ui.drag.menu == item.id {
                    RoundedRectangle(cornerRadius: radius).fill(Theme.accent.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.accent, lineWidth: 2))
                        .allowsHitTesting(false)
                }
            }
            // the room between two rows belongs to them, so there is no gap where nothing can be dropped
            .padding(.vertical, gap / 2)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { row.frame = $0 }
            .onAppear { ui.drag.show(row) }
            .onDisappear { ui.drag.hide(row) }
            .popover(isPresented: Binding(get: { ui.drag.menu == item.id }, set: { if !$0, ui.drag.menu == item.id { ui.drag.menu = nil } })) {
                RowMenu(item: item).environment(model).environment(ui)
            }
            .accessibilityAction(named: "Menu") { ui.drag.menu = item.id }
    }

    private func connect() {
        row.open = open
        row.button = item.type == .section ? 36 : 0
        row.find = { [model, id = item.id] in model.drop($0, over: id, part: $1) }
        row.put = { [model] in model.place($0, $1) }
    }
}

/// The empty place under a list: things dropped there go to its end.
struct ListEnd: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    /// nil: the list of bags
    let parent: String?
    @State private var row: TreeDrag.Row

    init(parent: String?) {
        self.parent = parent
        _row = State(initialValue: TreeDrag.Row("end-" + (parent ?? ""), isEnd: true))
    }

    var body: some View {
        Color.clear.frame(height: 110)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { row.frame = $0 }
            .onAppear {
                row.find = { [model, parent] id, _ in model.dropAtEnd(id, of: parent) }
                row.put = { [model] in model.place($0, $1) }
                ui.drag.show(row)
            }
            .onDisappear { ui.drag.hide(row) }
            .accessibilityHidden(true)
    }
}

/// The menu of a row, after holding it without sliding.
private struct RowMenu: View {
    let item: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { ItemMenu(item: item) }
            .buttonStyle(MenuRowStyle())
            .menuStyle(.button)
            .padding(.vertical, 6)
            .frame(width: 250)
            .presentationCompactAdaptation(.popover)
    }
}

private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .labelStyle(MenuLabelStyle())
            .font(.system(size: 16))
            .foregroundStyle(c.role == .destructive ? Color.red : Theme.ink)
            .padding(.horizontal, 16).frame(height: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.isPressed ? Theme.selb : .clear)
            .contentShape(Rectangle())
    }
}

private struct MenuLabelStyle: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View {
        HStack { c.title; Spacer(minLength: 8); c.icon.frame(width: 24) }
    }
}

/// What is in your hand, over everything else.
struct DragLayer: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    var body: some View {
        GeometryReader { g in
            if let id = ui.drag.held, let item = model.item(id) {
                let o = g.frame(in: .global).origin
                DragChip(item: item)
                    .shadow(color: .black.opacity(0.4), radius: 9, y: 5)
                    .position(x: ui.drag.point.x - o.x + 46, y: ui.drag.point.y - o.y - 30)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) { if !ui.drag.trace.isEmpty { Text(verbatim: "t").font(.system(size: 6)).accessibilityLabel(ui.drag.trace).accessibilityIdentifier("dragTrace") } } // TRACE
    }
}

/// What hangs on the finger.
private struct DragChip: View {
    let item: Item
    var body: some View {
        HStack(spacing: 9) {
            switch item.type {
            case .bag?: TintedIcon(icon: .bag, color: itemTint(item), size: 28)
            case .group?: TintedIcon(icon: .group, color: itemTint(item), size: 26)
            case .book?: TintedIcon(icon: .book, color: itemTint(item), size: 28)
            case .section?: TintedIcon(icon: .section, color: itemTint(item), size: 24)
            default: Image(systemName: item.isPDF ? "doc.richtext" : "doc.text").foregroundStyle(Theme.accent)
            }
            Text(item.title.isEmpty ? "Untitled" : item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 14).frame(height: 46).frame(maxWidth: 240)
        .background(RoundedRectangle(cornerRadius: 11).fill(Theme.pane2))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.accent, lineWidth: 1.5))
    }
}

/// The line that shows between which two it will go. For a section or group it stands around all that is in it.
private struct DropLine: ViewModifier {
    @Environment(AppUI.self) private var ui
    let id: String
    let indent: CGFloat

    func body(content: Content) -> some View {
        let side = ui.drag.drop.flatMap { $0.id == id && $0.side != .inside ? $0.side : nil }
        content.overlay(alignment: side == .before ? .top : .bottom) {
            if side != nil {
                HStack(spacing: 0) {
                    Circle().strokeBorder(Theme.accent, lineWidth: 2).frame(width: 9, height: 9)
                    Capsule().fill(Theme.accent).frame(height: 3)
                }
                .padding(.leading, indent)
                .frame(height: 9)
                .offset(y: side == .before ? -4.5 : 4.5)
                .allowsHitTesting(false)
            }
        }
        .zIndex(side == nil ? 0 : 1)
    }
}

/// Hangs the holding gesture on the scroll view a list is in, so taps and scrolling work as before until the press
/// is long enough.
private struct ListHold: UIViewRepresentable {
    let drag: TreeDrag
    func makeUIView(context: Context) -> ListHoldView { ListHoldView(drag) }
    func updateUIView(_ v: ListHoldView, context: Context) {}
}

private final class ListHoldView: UIView, UIGestureRecognizerDelegate {
    private let drag: TreeDrag
    private weak var scroll: UIScrollView?
    private lazy var press: UILongPressGestureRecognizer = {
        let g = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        g.minimumPressDuration = 0.32
        g.delegate = self
        return g
    }()
    private lazy var second: UITapGestureRecognizer = {
        let g = UITapGestureRecognizer(target: self, action: #selector(clicked(_:)))
        g.buttonMaskRequired = .secondary
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        return g
    }()

    init(_ d: TreeDrag) {
        drag = d
        super.init(frame: .zero)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        for g in [press, second] { g.view?.removeGestureRecognizer(g) }
        guard window != nil else { return }
        var v = superview
        while let u = v, !(u is UIScrollView) { v = u.superview }
        guard let s = v as? UIScrollView else { return }
        scroll = s
        drag.note("hung") // TRACE
        s.addGestureRecognizer(press)
        s.addGestureRecognizer(second)
        drag.add(s)
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: nil)
        if g.state != .changed { drag.note("state \(g.state.rawValue) " + drag.state(p)) } // TRACE
        switch g.state {
        case .began:
            guard drag.lift(at: p) else { g.isEnabled = false; g.isEnabled = true; return }
            scroll?.panGestureRecognizer.isEnabled = false
        case .changed: drag.slide(to: p)
        case .ended:
            drag.slide(to: p)
            drag.letGo(cancelled: false)
            scroll?.panGestureRecognizer.isEnabled = true
        default:
            drag.letGo(cancelled: true)
            scroll?.panGestureRecognizer.isEnabled = true
        }
    }

    @objc private func clicked(_ g: UITapGestureRecognizer) { drag.secondClick(at: g.location(in: nil)) }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private struct HoldsRows: ViewModifier {
    @Environment(AppUI.self) private var ui
    func body(content: Content) -> some View { content.background(ListHold(drag: ui.drag)) }
}

extension View {
    /// Hold to lift. `gap`: the room to the next row; `open`: what resting on it with something in hand does.
    func movable(_ item: Item, gap: CGFloat, radius: CGFloat = 10, open: (() -> Void)? = nil) -> some View {
        modifier(Movable(item: item, gap: gap, radius: radius, open: open))
    }
    func dropLine(_ id: String, indent: CGFloat = 4) -> some View { modifier(DropLine(id: id, indent: indent)) }
    /// for the content of a list's scroll view
    func holdsRows() -> some View { modifier(HoldsRows()) }
}
