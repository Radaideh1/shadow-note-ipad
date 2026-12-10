import XCTest
@testable import ShadowCore

/// Talks to the real Shadow Note server (server/shadow-sync.js). GitHub starts it before the tests and sets
/// SN_SERVER and SN_CODE; without them these tests are skipped.
final class WebSocketLink: SyncTransport {
    let engine: SyncEngine
    let task: URLSessionWebSocketTask

    init(url: URL, engine: SyncEngine) {
        self.engine = engine
        task = URLSession(configuration: .default).webSocketTask(with: url)
        task.maximumMessageSize = 64 * 1024 * 1024
        engine.transport = self
    }

    func open(code: String) {
        task.resume()
        engine.opened(code: code)
        listen()
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        engine.closed()
    }

    func send(_ text: String) { task.send(.string(text)) { _ in } }

    private func listen() {
        task.receive { [weak self] result in
            guard let self else { return }
            if case .success(.string(let s)) = result {
                DispatchQueue.main.async { self.engine.receive(s); self.listen() }
            }
        }
    }
}

final class RealServerTests: XCTestCase {
    var dirs: [URL] = []

    override func tearDownWithError() throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
    }

    func waitUntil(_ what: String, timeout: TimeInterval = 15, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !ok() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertTrue(ok(), "timed out waiting: \(what)")
    }

    func device() throws -> (Library, SyncEngine) {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("sn-real-" + UUID().uuidString)
        dirs.append(d)
        let lib = Library(store: try FileStore(root: d))
        return (lib, SyncEngine(library: lib))
    }

    func testSyncWithTheRealServer() throws {
        let env = ProcessInfo.processInfo.environment
        guard let s = env["SN_SERVER"], let url = URL(string: s), let code = env["SN_CODE"], !code.isEmpty else {
            throw XCTSkip("SN_SERVER and SN_CODE are not set")
        }

        // iPad A writes, the server keeps it
        let (a, ea) = try device()
        let la = WebSocketLink(url: url, engine: ea)
        la.open(code: code)
        waitUntil("A connects") { ea.status == .ok }
        let bag = try a.add(.bag, under: nil, title: "From the iPad")
        let book = try a.add(.book, under: bag.id, title: "Physics فيزياء")
        let sec = try a.add(.section, under: book.id, title: "Week 1")
        let page = try a.add(.page, under: sec.id, title: "Ohm's law")
        var doc = try XCTUnwrap(a.store.loadDoc(id: page.id))
        doc.strokes.append(Stroke(tool: .pen, color: "auto", width: 2.5, points: [10, 20, 0.5, 40, 60, 0.75]))
        try a.saveLocal(doc)
        try a.addFile(FileMeta(id: "realpdf1", name: "Lecture.pdf", type: "application/pdf", size: 9), bytes: Data("%PDF-1.4\n".utf8))
        ea.push()
        waitUntil("A has sent everything") { !a.hasPending && !ea.busy }

        // iPad B connects later and gets all of it
        let (b, eb) = try device()
        let lb = WebSocketLink(url: url, engine: eb)
        lb.open(code: code)
        waitUntil("B receives the page and the PDF") { b.items[page.id] != nil && b.store.hasFile(id: "realpdf1") }
        XCTAssertEqual(eb.status, .ok)
        XCTAssertEqual(b.children(of: bag.id).map(\.title), ["Physics فيزياء"])
        XCTAssertEqual(b.store.loadDoc(id: page.id)?.strokes.first?.points, [10, 20, 0.5, 40, 60, 0.75])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(b.store.fileURL(id: "realpdf1"))), Data("%PDF-1.4\n".utf8))

        // a change on B reaches A while both are connected
        var renamed = try XCTUnwrap(b.items[book.id]); renamed.title = "Physics 101"
        try b.update(renamed)
        eb.push()
        waitUntil("A sees B's change") { a.items[book.id]?.title == "Physics 101" }

        // a wrong code is refused
        let (_, ec) = try device()
        let lc = WebSocketLink(url: url, engine: ec)
        lc.open(code: "000000-000000")
        waitUntil("wrong code refused") { if case .error = ec.status { return true }; return false }

        la.close(); lb.close(); lc.close()
    }
}
