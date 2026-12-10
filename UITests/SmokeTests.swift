import XCTest

/// Opens the app in the iPad simulator, opens a page, writes on it, changes the paper and opens Settings.
final class SmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testOpenAPageAndWrite() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()

        // the Bags pane shows the sample book, and the book pane its page
        XCTAssertTrue(app.staticTexts["Test book"].firstMatch.waitForExistence(timeout: 20), "the Bags pane should list the book")
        let page = app.staticTexts["Test page"]
        XCTAssertTrue(page.waitForExistence(timeout: 10), "the book pane should list the page")
        page.tap()

        // the page opens with its ink
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "the page canvas should appear")
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // let a finger draw (the simulator has no Apple Pencil) and write a line
        let finger = app.buttons["Finger draws"]
        XCTAssertTrue(finger.waitForExistence(timeout: 5), "the Draw tab should be open")
        finger.tap()
        expectation(for: NSPredicate(format: "label == %@", "Page, finger drawing"), evaluatedWith: canvas)
        waitForExpectations(timeout: 5)
        print("CANVAS FRAME: \(canvas.frame) WINDOW: \(app.windows.firstMatch.frame)")
        let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.55))
        let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.62))
        a.press(forDuration: 0.1, thenDragTo: b)
        expectation(for: NSPredicate(format: "value == %@", "3 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // undo takes it away again
        app.buttons["Undo"].tap()
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // the View tab changes the paper and the ink stays
        app.buttons["View"].tap()
        let guides = app.buttons["A4 guides"]
        XCTAssertTrue(guides.waitForExistence(timeout: 5))
        guides.tap()
        app.buttons["Zoom out"].tap()
        sleep(2)
        XCTAssertEqual(canvas.value as? String, "2 strokes")

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Page with ink"
        shot.lifetime = .keepAlways
        add(shot)

        // Settings open and close
        app.buttons["Settings"].tap()
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
    }
}
