import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ShadowCore

extension UTType {
    /// a bag, group, book, section or page on its way to another place in the lists (only inside this app)
    static let shadowItem = UTType(exportedAs: "app.shadownote.item")
}

/// What is being dragged in the lists, and where it would go if you let go now.
@Observable
@MainActor
final class TreeDrag {
    private(set) var drop: TreeDrop?
    @ObservationIgnored var id: String?
    /// the row the finger is over
    @ObservationIgnored private var over = ""
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let scrolls = NSHashTable<UIScrollView>.weakObjects()
    @ObservationIgnored private var roll: Task<Void, Never>?
    @ObservationIgnored private var finger = CGPoint.zero
    @ObservationIgnored private var movedAt = Date.distantPast

    /// `open`: what happens when the finger rests on the row (a closed section opens, a book shows its sections).
    func enter(_ row: String, open: (() -> Void)?) {
        over = row
        waiting?.cancel()
        guard let open else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, self?.over == row else { return }
            withAnimation(.snappy) { open() }
        }
    }

    func update(_ row: String, _ d: TreeDrop?, finger p: CGPoint) {
        over = row
        if drop != d { drop = d }
        finger = p
        movedAt = Date()
        rollIfNeeded()
    }

    func leave(_ row: String) {
        guard over == row else { return }
        stop()
    }

    func stop() {
        over = ""
        waiting?.cancel()
        roll?.cancel()
        roll = nil
        if drop != nil { drop = nil }
    }

    // MARK: near the top or bottom edge the list scrolls by itself

    func add(_ s: UIScrollView) { scrolls.add(s) }

    /// how far to scroll now: more the closer the finger is to the edge
    private func speed() -> (UIScrollView, CGFloat)? {
        for s in scrolls.allObjects where s.window != nil {
            let f = s.convert(s.bounds, to: nil)
            guard f.minX <= finger.x, finger.x <= f.maxX, f.insetBy(dx: 0, dy: -30).contains(finger) else { continue }
            let zone: CGFloat = 56
            let up = f.minY + zone - finger.y, down = finger.y - (f.maxY - zone)
            let v = down > 0 ? min(down / zone, 1) * 9 : up > 0 ? -min(up / zone, 1) * 9 : 0
            let y = min(max(0, s.contentOffset.y + v), max(0, s.contentSize.height - s.bounds.height))
            return y == s.contentOffset.y ? nil : (s, y)
        }
        return nil
    }

    private func rollIfNeeded() {
        guard roll == nil, speed() != nil else { return }
        roll = Task { [weak self] in
            while !Task.isCancelled, let self, Date().timeIntervalSince(self.movedAt) < 4, let (s, y) = self.speed() {
                s.contentOffset.y = y
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            if !Task.isCancelled { self?.roll = nil }
        }
    }
}

// MARK: - rows

/// A row you can hold and drag to another place, and drop others on.
private struct Movable: ViewModifier {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    let item: Item
    let gap: CGFloat
    let radius: CGFloat
    let open: (() -> Void)?
    @State private var place = Place()

    /// where the row is; kept without drawing the row again at every scroll step
    final class Place { var frame = CGRect.zero }

    func body(content: Content) -> some View {
        content
            .overlay {
                if ui.drag.drop == TreeDrop(id: item.id, side: .inside) {
                    RoundedRectangle(cornerRadius: radius).fill(Theme.accent.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.accent, lineWidth: 2))
                        .allowsHitTesting(false)
                }
            }
            // the room between two rows belongs to them, so there is no gap where nothing can be dropped
            .padding(.vertical, gap / 2)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.frame = $0 }
            .onDrag {
                ui.drag.stop()
                ui.drag.id = item.id
                let p = NSItemProvider()
                let data = Data(item.id.utf8)
                p.registerDataRepresentation(forTypeIdentifier: UTType.shadowItem.identifier, visibility: .ownProcess) { done in
                    done(data, nil)
                    return nil
                }
                return p
            } preview: { DragChip(item: item) }
            .onDrop(of: [.shadowItem], delegate: RowDrop(model: model, drag: ui.drag, row: item.id, place: place, open: open,
                                                         find: { id, part in model.drop(id, over: item.id, part: part) }))
    }
}

/// The empty place under a list: things dropped there go to its end.
struct ListEnd: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui
    /// nil: the list of bags
    let parent: String?
    @State private var place = Movable.Place()

    var body: some View {
        Color.clear.frame(height: 110).contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place.frame = $0 }
            .onDrop(of: [.shadowItem], delegate: RowDrop(model: model, drag: ui.drag, row: "end-" + (parent ?? ""), place: place, open: nil,
                                                         find: { id, _ in model.dropAtEnd(id, of: parent) }))
            .accessibilityHidden(true)
    }
}

@MainActor
private struct RowDrop: DropDelegate {
    let model: LibraryModel
    let drag: TreeDrag
    let row: String
    let place: Movable.Place
    let open: (() -> Void)?
    let find: (String, Double) -> TreeDrop?

    private func at(_ info: DropInfo) -> TreeDrop? {
        drag.id.flatMap { find($0, Double(info.location.y / max(place.frame.height, 1))) }
    }

    func validateDrop(info: DropInfo) -> Bool { drag.id != nil }
    func dropEntered(info: DropInfo) { drag.enter(row, open: drag.id == row ? nil : open) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let d = at(info)
        drag.update(row, d, finger: CGPoint(x: place.frame.minX + info.location.x, y: place.frame.minY + info.location.y))
        return DropProposal(operation: d == nil ? .cancel : .move)
    }
    func dropExited(info: DropInfo) { drag.leave(row) }
    func performDrop(info: DropInfo) -> Bool {
        let d = at(info), id = drag.id
        drag.stop()
        drag.id = nil
        guard let d, let id else { return false }
        withAnimation(.snappy) { model.place(id, d) }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        return true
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

/// Tells `TreeDrag` which scroll view a list is in.
private struct ScrollFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void
    final class Finder: UIView {
        var found: ((UIScrollView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var v = superview
            while let u = v, !(u is UIScrollView) { v = u.superview }
            if let s = v as? UIScrollView { found?(s) }
        }
    }
    func makeUIView(context: Context) -> Finder {
        let v = Finder()
        v.isUserInteractionEnabled = false
        v.found = found
        return v
    }
    func updateUIView(_ v: Finder, context: Context) {}
}

private struct RollsWhileDragging: ViewModifier {
    @Environment(AppUI.self) private var ui
    func body(content: Content) -> some View { content.background(ScrollFinder { ui.drag.add($0) }) }
}

extension View {
    /// Hold and drag. `gap`: the room to the next row; `open`: what resting on it with something in hand does.
    func movable(_ item: Item, gap: CGFloat, radius: CGFloat = 10, open: (() -> Void)? = nil) -> some View {
        modifier(Movable(item: item, gap: gap, radius: radius, open: open))
    }
    func dropLine(_ id: String, indent: CGFloat = 4) -> some View { modifier(DropLine(id: id, indent: indent)) }
    /// for the content of a list's scroll view
    func rollsWhileDragging() -> some View { modifier(RollsWhileDragging()) }
}
