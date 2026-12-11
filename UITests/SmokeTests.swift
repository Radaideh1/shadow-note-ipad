import XCTest

/// Opens the app in the iPad simulator, opens a page, writes on it, changes the paper and opens Settings.
final class SmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Start the app with test notes and wait until it is really up (the CI simulator can be slow to start it).
    static func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 90)
        sleep(4)
        return app
    }

    func testOpenAPageAndWrite() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()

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

        // Shape: a line, then (tap Shape again) a rectangle of 4 lines
        let shapeTool = app.buttons["Shape"]
        shapeTool.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        expectation(for: NSPredicate(format: "value == %@", "3 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        shapeTool.tap()
        let rect = app.buttons["Rectangle"]
        XCTAssertTrue(rect.waitForExistence(timeout: 5), "tapping Shape again shows the shapes")
        rect.tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.7)))
        expectation(for: NSPredicate(format: "value == %@", "7 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // Eraser options: erase everything, then Undo brings it back
        let eraser = app.buttons["Eraser"]
        eraser.tap()
        eraser.tap()
        let eraseAll = app.buttons["Erase everything on this page"]
        XCTAssertTrue(eraseAll.waitForExistence(timeout: 5), "tapping the eraser again shows its options")
        XCTAssertTrue(app.switches["Scribble to erase"].exists, "the scribble switch is there")
        eraseAll.tap()
        let confirm = app.buttons["Erase all ink"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        expectation(for: NSPredicate(format: "value == %@", "0 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        if app.popovers.firstMatch.exists { app.popovers.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: -0.5, dy: 0.5)).tap() }
        let undo = app.buttons["Undo"].firstMatch
        undo.tap()
        expectation(for: NSPredicate(format: "value == %@", "7 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        undo.tap()
        undo.tap()
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // the tool wheel: hold still on the page, pick a highlighter; no stray dot is left
        app.buttons["Pen 1"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 2.0)
        let wheelPick = app.buttons["wheel.Highlighter 1"]
        XCTAssertTrue(wheelPick.waitForExistence(timeout: 5), "holding still opens the tool wheel")
        XCTAssertTrue(app.buttons["wheel.Eraser"].exists && app.buttons["wheel.Lasso"].exists)
        wheelPick.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["Highlighter 1"])
        waitForExpectations(timeout: 5)
        XCTAssertFalse(wheelPick.exists, "the wheel closes after picking")
        sleep(1)
        XCTAssertEqual(canvas.value as? String, "2 strokes", "opening the wheel leaves no dot")
        app.buttons["Pen 1"].tap()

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

    /// A 40-page PDF: opens quickly, jumps to any page, and a page seen a moment ago comes back from memory.
    func testPDFIsFastAndRemembersPages() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()

        let item = app.staticTexts["Test PDF"]
        XCTAssertTrue(item.waitForExistence(timeout: 20), "the book pane should list the PDF page")
        let opened = Date()
        item.tap()
        let pill = app.buttons["pdfPagePill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 15), "a PDF page shows its page pill")

        // the longest the screen was blocked since the PDF opened or the last page jump (a freeze shows here)
        func checkStall(_ why: String) {
            let status = pill.value as? String ?? ""
            if let ms = Int(status.components(separatedBy: "stall ").last ?? "") {
                XCTAssertLessThan(ms, 1500, "the app must not freeze (\(why))")
            }
        }

        func ready(_ n: Int, _ why: String) {
            expectation(for: NSPredicate(format: "value BEGINSWITH %@ AND NOT (value CONTAINS 'loading')", "\(n): "), evaluatedWith: pill)
            waitForExpectations(timeout: 15)
            print("PDF STATUS page \(n) (\(why)): \(pill.value as? String ?? "?")")
            checkStall(why)
        }
        ready(1, "opened")
        print("PDF TIMING: first page drawn \(Int(Date().timeIntervalSince(opened) * 1000)) ms after tapping (includes UI test overhead)")

        // menu items can show up as buttons or menu items, depending on the iOS version
        func menuItem(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }

        // tap the pill where it is (the corner of the screen confuses the automatic "make visible" step)
        func tapPill() { pill.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }

        func go(_ n: Int) {
            tapPill()
            let goTo = menuItem("Go to page…")
            XCTAssertTrue(goTo.waitForExistence(timeout: 5))
            goTo.tap()
            let field = app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.typeText("\(n)")
            app.alerts.buttons["Go"].tap()
        }

        go(30); ready(30, "jump far")
        go(2); ready(2, "jump back")
        go(10); ready(10, "look something up")
        // straight back to page 2: shown from memory, never "loading"
        go(2)
        expectation(for: NSPredicate(format: "value BEGINSWITH %@", "2: memory"), evaluatedWith: pill)
        waitForExpectations(timeout: 3)
        print("PDF STATUS page 2 (straight back): \(pill.value as? String ?? "?")")
        checkStall("straight back to page 2")

        // all the pages down the side
        tapPill()
        let show = menuItem("Show pages")
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        show.tap()
        let five = app.buttons["Page 5"]
        XCTAssertTrue(five.waitForExistence(timeout: 5), "the pages panel lists the pages")
        five.tap()
        ready(5, "from the pages panel")

        // write on the PDF (the app reopens on the last tab used, so open Draw first)
        let canvas = app.otherElements["pageCanvas"]
        app.buttons["Draw"].tap()
        let fingerDraws = app.buttons["Finger draws"]
        XCTAssertTrue(fingerDraws.waitForExistence(timeout: 5))
        fingerDraws.tap()
        expectation(for: NSPredicate(format: "label == %@", "Page, finger drawing"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        expectation(for: NSPredicate(format: "value == %@", "1 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)

        // export: all 40 pages with the ink, ready to share or print
        app.buttons["Home"].tap()
        let export = app.buttons["Export"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        let exportStart = Date()
        export.tap()
        let share = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sharePDF' OR label BEGINSWITH 'Share or save the PDF'")).firstMatch
        let made = share.waitForExistence(timeout: 45)
        if !made {
            // say what the export sheet shows instead
            print("EXPORT SHEET: " + app.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label).joined(separator: " | "))
        }
        XCTAssertTrue(made, "the export PDF is made")
        print("PDF TIMING: export of 40 pages took \(Int(Date().timeIntervalSince(exportStart) * 1000)) ms")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "All 40 pages of this PDF, with your notes.")).firstMatch.exists)
        app.buttons["Done"].tap()

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "PDF page"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
