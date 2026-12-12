import Foundation
import ShadowCore

/// Keeps a WebSocket open to the Shadow Note server on your PC and passes messages to the `SyncEngine`.
/// Reconnects by itself (1.5 s, 3 s, 6 s … up to 30 s) whenever the connection drops.
/// Used from the main thread only.
final class SyncClient: NSObject, SyncTransport {
    let engine: SyncEngine
    private(set) var address = ""
    private(set) var code = ""
    private(set) var enabled = false

    private lazy var session = URLSession(configuration: .default)
    private var task: URLSessionWebSocketTask?
    private var retry = 0
    private var reconnect: DispatchWorkItem?
    private var heartbeat: Timer?

    /// big messages (whole pages, PDFs) are read and written here, never on the main thread
    private let work = DispatchQueue(label: "shadow-note.sync", qos: .utility)

    init(engine: SyncEngine) {
        self.engine = engine
        super.init()
        engine.transport = self
        engine.encodeQueue = work
    }

    /// `my-pc.tailnet.ts.net`, `https://…` or `wss://…` → a WebSocket address.
    static func socketURL(_ address: String) -> URL? {
        var a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty else { return nil }
        let lower = a.lowercased()
        if lower.hasPrefix("https://") { a = "wss://" + String(a.dropFirst(8)) }
        else if lower.hasPrefix("http://") { a = "ws://" + String(a.dropFirst(7)) }
        else if !lower.hasPrefix("ws://") && !lower.hasPrefix("wss://") { a = "wss://" + a }
        guard let u = URL(string: a), u.host != nil else { return nil }
        return u
    }

    func start(address: String, code: String) {
        stop()
        self.address = address; self.code = code; enabled = true; retry = 0
        connect()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        enabled = false
        reconnect?.cancel(); reconnect = nil
        heartbeat?.invalidate(); heartbeat = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        engine.closed(switchedOff: true)
    }

    /// The app came back to the screen: reconnect straight away if needed.
    func wake() {
        guard enabled, task == nil else { return }
        reconnect?.cancel(); retry = 0
        connect()
    }

    // MARK: SyncTransport

    func send(_ text: String) {
        task?.send(.string(text)) { [weak self] error in
            if error != nil { DispatchQueue.main.async { self?.dropped() } }
        }
    }

    // MARK: private

    private func connect() {
        guard enabled else { return }
        guard let url = Self.socketURL(address) else { engine.failed("Check the server address"); return }
        let t = session.webSocketTask(with: url)
        t.maximumMessageSize = 300 * 1024 * 1024 // whole PDFs travel in one message
        task = t
        t.resume()
        engine.opened(code: code)
        listen(t)
    }

    private func listen(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self, work] result in
            // the message is read from its text in the background; messages are still handled one at a time, in order
            work.async {
                var parsed: JSON?
                var failed = false
                switch result {
                case .success(.string(let s)): parsed = try? JSON.parse(Data(s.utf8))
                case .success(.data(let d)): parsed = try? JSON.parse(d)
                case .success: break
                case .failure: failed = true
                }
                DispatchQueue.main.async {
                    guard let self, self.task === t else { return }
                    if failed { self.dropped(); return }
                    if let m = parsed { self.engine.receive(message: m) }
                    if self.engine.status == .ok { self.retry = 0 }
                    self.listen(t)
                }
            }
        }
    }

    private func dropped() {
        guard task != nil else { return }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        engine.closed()
        guard enabled else { return }
        if case .error = engine.status { return } // a wrong code will not fix itself
        let delay = min(30, 1.5 * pow(2, Double(retry)))
        retry += 1
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        reconnect = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func tick() {
        guard let t = task else { return }
        t.sendPing { [weak self] error in
            if error != nil { DispatchQueue.main.async { self?.dropped() } }
        }
        if engine.busy, let since = engine.busySince, Date().timeIntervalSince(since) > 30 { engine.unstick() }
        else { engine.push() }
    }
}
