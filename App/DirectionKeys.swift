import GameController

/// Ctrl+Shift on a keyboard: from the right side the writing runs from the right, from the left side from the left.
/// The keys are read from the keyboard itself, so it works for the text, the page title and before you start typing.
@MainActor
final class DirectionKeys {
    static let shared = DirectionKeys()
    var turn: ((_ rtl: Bool) -> Void)?
    private var down = Set<GCKeyCode>()
    private var right = false
    /// a letter came between: it was a shortcut like Ctrl+Shift+V
    private var other = false
    private var both = false

    private static let control: Set<GCKeyCode> = [.leftControl, .rightControl], shift: Set<GCKeyCode> = [.leftShift, .rightShift]

    func start() {
        NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DirectionKeys.shared.listen() }
        }
        listen()
    }

    private func listen() {
        down = []
        GCKeyboard.coalesced?.keyboardInput?.keyChangedHandler = { _, _, code, pressed in
            MainActor.assumeIsolated { DirectionKeys.shared.key(code, pressed) }
        }
    }

    private func key(_ code: GCKeyCode, _ pressed: Bool) {
        let mine = Self.control.contains(code) || Self.shift.contains(code)
        if pressed {
            guard mine else { other = true; return }
            if down.isEmpty { other = false; right = false; both = false }
            down.insert(code)
            // one of the two at the right is enough: many keyboards have no Ctrl there
            if code == .rightControl || code == .rightShift { right = true }
            if !down.isDisjoint(with: Self.control), !down.isDisjoint(with: Self.shift) { both = true }
        } else if mine {
            if both, !other { turn?(right); both = false }
            down.remove(code)
        }
    }
}
