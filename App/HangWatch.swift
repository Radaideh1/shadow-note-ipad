import Foundation
import QuartzCore

/// For the automatic tests: measures the longest time the main thread (the screen) was blocked.
/// Every 50 ms a background timer asks the main thread to answer; the wait is the stall.
enum HangWatch {
    private static let lock = NSLock()
    private static var _max = 0.0
    private static var timer: DispatchSourceTimer?

    static var maxMs: Int { lock.lock(); defer { lock.unlock() }; return Int(_max * 1000) }

    static func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInteractive))
        t.schedule(deadline: .now() + 1, repeating: .milliseconds(50))
        t.setEventHandler {
            let sent = CACurrentMediaTime()
            DispatchQueue.main.async {
                let wait = CACurrentMediaTime() - sent
                lock.lock(); _max = max(_max, wait); lock.unlock()
            }
        }
        t.resume()
        timer = t
    }

    static func reset() { lock.lock(); _max = 0; lock.unlock() }
}
