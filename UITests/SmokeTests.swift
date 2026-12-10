import XCTest

/// Opens the app in the iPad simulator, opens a page and writes on it.
final class SmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testOpenAPageAndWrite() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()

        // the library shows the sample notebook, already open
        let page = app.staticTexts["Test page"]
        if !page.waitForExistence(timeout: 10) {
            // the sidebar may be tucked away: open it
            let show = app.buttons["Show Sidebar"]
            if show.exists { show.tap() }
        }
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the sample page should be listed")
        page.tap()

        // the page opens with its ink
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "the page canvas should appear")
        XCTAssertEqual(canvas.value as? String, "2 strokes")

        // let a finger draw (the simulator has no Apple Pencil) and write a line
        let finger = app.buttons["Finger draws"]
        XCTAssertTrue(finger.waitForExistence(timeout: 5))
        finger.tap()
        let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.55))
        let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.62))
        a.press(forDuration: 0.1, thenDragTo: b)

        // it is saved a moment later
        let saved = NSPredicate(format: "value == %@", "3 strokes")
        expectation(for: saved, evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // undo takes it away again
        app.buttons["Undo"].tap()
        let back = NSPredicate(format: "value == %@", "2 strokes")
        expectation(for: back, evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Page with ink"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
