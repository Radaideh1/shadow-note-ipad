import SwiftUI
import UIKit

/// The pens in the toolbar. Hold one and slide: it lifts, follows your finger, and the others step aside as it
/// passes them; let go and it settles there.
struct PenStrip<Button: View>: View {
    @Environment(Editor.self) private var editor
    @ViewBuilder let button: (PenDef) -> Button
    /// the picture of the pen that follows the finger
    let picture: (PenDef) -> PenPicture

    @State private var held: String?
    @State private var x: CGFloat = 0
    private let slot: CGFloat = 47

    var body: some View {
        HStack(spacing: 3) {
            ForEach(editor.pens) { pen in
                button(pen)
                    .accessibilityValue(pen.color)
                    .opacity(held == pen.id ? 0.001 : 1)
            }
        }
        .background(StripDrag { moved($0, $1) })
        .overlay(alignment: .leading) {
            if let held, let pen = editor.pen(held) {
                picture(pen)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.pane))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.accent, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.35), radius: 7, y: 4)
                    .scaleEffect(1.14)
                    .offset(x: x - 22)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
        }
    }

    private func moved(_ state: UIGestureRecognizer.State, _ at: CGFloat) {
        let count = editor.pens.count
        let place = min(max(Int(at / slot), 0), count - 1)
        switch state {
        case .began:
            held = editor.pens[place].id
            editor.penMoveEnds = .distantFuture
            x = at
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .changed:
            guard let held, let now = editor.pens.firstIndex(where: { $0.id == held }) else { return }
            x = min(max(at, 10), CGFloat(count) * slot - 13)
            // it takes the next place once it is well over it, so it does not flicker on the border
            let middle = CGFloat(now) * slot + 22
            if place != now, abs(at - middle) > slot * 0.6 {
                withAnimation(.snappy(duration: 0.22)) { editor.movePen(held, to: place) }
                UISelectionFeedbackGenerator().selectionChanged()
            }
        default:
            guard let id = held else { return }
            editor.penMoveEnds = Date()
            editor.savePens()
            let end = editor.pens.firstIndex { $0.id == id } ?? 0
            withAnimation(.snappy(duration: 0.18)) { x = CGFloat(end) * slot + 22 } completion: {
                if editor.penMoveEnds != .distantFuture { held = nil }
            }
        }
    }
}

/// Press-and-slide on a strip inside a scroll view. It hangs on the scroll view itself, so taps on the buttons and
/// scrolling work as before until the press is long enough.
private struct StripDrag: UIViewRepresentable {
    let onMove: (UIGestureRecognizer.State, CGFloat) -> Void

    func makeUIView(context: Context) -> StripDragView { StripDragView() }
    func updateUIView(_ v: StripDragView, context: Context) { v.onMove = onMove }
}

private final class StripDragView: UIView, UIGestureRecognizerDelegate {
    var onMove: ((UIGestureRecognizer.State, CGFloat) -> Void)?
    private weak var scroll: UIScrollView?
    private lazy var press: UILongPressGestureRecognizer = {
        let g = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
        g.minimumPressDuration = 0.28
        g.delegate = self
        return g
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        press.view?.removeGestureRecognizer(press)
        guard window != nil else { return }
        var v = superview
        while let u = v, !(u is UIScrollView) { v = u.superview }
        scroll = v as? UIScrollView
        scroll?.addGestureRecognizer(press)
    }

    @objc private func pressed(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began: scroll?.panGestureRecognizer.isEnabled = false
        case .changed: break
        default: scroll?.panGestureRecognizer.isEnabled = true
        }
        onMove?(g.state, g.location(in: self).x)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool { bounds.contains(touch.location(in: self)) }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
