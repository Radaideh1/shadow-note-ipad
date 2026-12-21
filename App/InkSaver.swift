import Foundation
import UIKit
import PencilKit
import ShadowCore

/// Turns the drawing on screen into saved strokes in the background, one save after another, so writing on a
/// busy page never waits for it (a page with a thousand strokes took a moment on the main thread at every pause).
///
/// It keeps the fingerprints of what was saved last (`InkConvert.Originals`): strokes you did not touch keep
/// their ids and points exactly. Those are only touched on its own queue.
///
/// Results come back on the main thread in order. `finish()` waits for every conversion on its way and hands
/// the results over at once: used before anything reads the page from the library (leaving the page, the app
/// going away, export).
final class InkSaver {
    private let queue = DispatchQueue(label: "shadow-note.ink", qos: .userInitiated)
    /// only touched on `queue`
    private var originals: InkConvert.Originals = [:]

    private let lock = NSLock()
    /// finished conversions waiting to be handed over (guarded by `lock`)
    private var ready: [(Int, [Stroke])] = []
    /// main thread only
    private var handlers: [Int: ([Stroke]) -> Void] = [:]
    private var next = 0

    /// A conversion is on its way (main thread).
    var busy: Bool { !handlers.isEmpty }

    /// A page was opened (or its ink replaced): these are the strokes as saved.
    func reset(_ o: InkConvert.Originals) {
        queue.async { [self] in originals = o }
    }

    /// Convert in the background; `done` runs on the main thread with the strokes, in the order asked.
    func convert(_ drawing: PKDrawing, auto: UIColor, done: @escaping ([Stroke]) -> Void) {
        next += 1
        let n = next
        handlers[n] = done
        queue.async { [self] in
            let saved = InkConvert.strokes(from: drawing, originals: originals, auto: auto)
            originals = saved.originals
            lock.lock(); ready.append((n, saved.strokes)); lock.unlock()
            DispatchQueue.main.async { [self] in deliver() }
        }
    }

    /// Convert right now, waiting for any conversion before it (export, templates, a new page colour).
    func convertNow(_ drawing: PKDrawing, auto: UIColor) -> [Stroke] {
        finish()
        return queue.sync {
            let saved = InkConvert.strokes(from: drawing, originals: originals, auto: auto)
            originals = saved.originals
            return saved.strokes
        }
    }

    /// Wait for every conversion on its way and hand the results over now (main thread).
    func finish() {
        guard busy else { return }
        queue.sync {}
        deliver()
    }

    private func deliver() {
        lock.lock()
        let done = ready
        ready.removeAll()
        lock.unlock()
        for (n, strokes) in done.sorted(by: { $0.0 < $1.0 }) {
            handlers.removeValue(forKey: n)?(strokes)
        }
    }
}
