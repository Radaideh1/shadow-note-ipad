import Foundation
import Observation
import ShadowCore

/// The state the ribbon and the page share: tool, toggles, zoom and the page's paper.
@Observable
@MainActor
final class Editor {
    var tool: PenTool = .pen(0)
    var fingerDraws = false
    var ruler = false
    var reading = false
    /// shown in the View tab
    var zoomPercent = 100
    /// the open page's paper settings
    var paper: [String: JSON] = [:]

    @ObservationIgnored weak var host: PageCanvasHost?

    func undo() { host?.undo() }
    func redo() { host?.redo() }
    func zoom(by factor: CGFloat) { host?.zoom(by: factor) }
    func fit() { host?.fitWidth() }
    func setPaper(_ key: String, _ value: JSON) { host?.setPaper(key, value) }
    func insertPicture(_ data: Data) { host?.insertPicture(data) }

    var rule: String { paper["rule"]?.string ?? "lines-college" }
    var ruleColor: String { paper["color"]?.string ?? "blue" }
    var a4: Bool { paper["a4"]?.truthy ?? false }
    var landscape: Bool { paper["orient"]?.string == "l" }
    var margin: Bool { paper["margin"]?.bool ?? true }
    var pageColor: String? { paper["bg"]?.string }
}
