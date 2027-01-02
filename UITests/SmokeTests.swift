import XCTest
import UIKit

/// Opens the app in the iPad simulator, opens a page, writes on it, changes the paper and opens Settings.
final class SmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    /// Start the app with test notes and wait until it is really up (the CI simulator can be slow to start it).
    static func launch(_ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + more
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 90)
        sleep(4)
        return app
    }

    /// The simulator's keyboard shows before it takes keys the first time: wait until its keys are really there.
    static func keyboardReady(_ app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.keys.firstMatch.waitForExistence(timeout: 20), "the keyboard opens")
        sleep(3)
        // on a new simulator iOS first covers the keys with how to slide over them, and no key gets through
        let intro = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch
        if intro.exists {
            app.buttons["Continue"].firstMatch.tap()
            // keys typed while it goes away are lost
            _ = intro.waitForNonExistence(timeout: 20)
            sleep(6)
        }
    }

    /// Waits until the box says something that fits (on a busy machine keys can take many seconds to arrive).
    @discardableResult
    private static func says(_ box: XCUIElement, within s: Double = 30, _ fits: (String) -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while Date() < end {
            if box.exists, fits(box.value as? String ?? "") { return true }
            usleep(500_000)
        }
        return false
    }

    /// The Life bag: a task written in the planner gets a time, is counted, and shows on the dashboard; then back to the notes.
    func testLifeBag() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-ui.nav", "all", "-ui.lifeBook", "planner"])
        let life = app.buttons["lifeBag"].firstMatch
        XCTAssertTrue(life.waitForExistence(timeout: 30))
        life.tap()
        let add = app.textFields["add-main"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20), "the planner opens")
        add.tap()
        Self.keyboardReady(app)
        add.typeText("Homework\n")
        let options = app.buttons["Options for Homework"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 30), "the task is in the list")
        options.tap()
        app.buttons["Plan in…"].firstMatch.tap()
        let period = app.buttons["Asr"].firstMatch
        XCTAssertTrue(period.waitForExistence(timeout: 10))
        period.tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        Self.shot(app, "life-time")
        save.tap()
        XCTAssertTrue(app.staticTexts["No category"].firstMatch.waitForExistence(timeout: 10), "its time is counted")
        Self.shot(app, "life-planner")
        app.buttons["Planner settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 10))
        Self.shot(app, "life-settings")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(2)
        // (back to the notes: the chosen bag is remembered, and the other tests start there)
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test bag'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Test page"].firstMatch.waitForExistence(timeout: 15))
    }

    /// The Life bag's first page: the time, the prayers and today.
    func testLifeDashboard() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-ui.nav", "all", "-ui.lifeBook", "dashboard"])
        let life = app.buttons["lifeBag"].firstMatch
        XCTAssertTrue(life.waitForExistence(timeout: 30))
        life.tap()
        XCTAssertTrue(app.staticTexts["Prayer times"].firstMatch.waitForExistence(timeout: 20))
        Self.shot(app, "life-dashboard")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test bag'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Test page"].firstMatch.waitForExistence(timeout: 15))
    }

    /// An event, a habit, a goal and a journal entry are made in their books and show in the planner and the dashboard.
    func testLifeBooks() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-ui.nav", "all"])
        let life = app.buttons["lifeBag"].firstMatch
        XCTAssertTrue(life.waitForExistence(timeout: 30))
        life.tap()
        func panes() {
            // (a day of the journal takes the whole screen)
            let show = app.buttons["Show bags, books and pages"].firstMatch
            if show.exists { show.tap(); sleep(1) }
        }
        func book(_ name: String) {
            let b = app.buttons[name].firstMatch
            if !b.exists { panes() }
            XCTAssertTrue(b.waitForExistence(timeout: 15), name)
            b.tap()
        }
        func make(_ button: String, _ field: String, _ text: String) {
            book(button)
            let f = app.textFields[field].firstMatch
            XCTAssertTrue(f.waitForExistence(timeout: 15), field)
            f.tap()
            Self.keyboardReady(app)
            f.typeText(text)
        }
        func save() {
            app.buttons["Save"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Save"].firstMatch.waitForNonExistence(timeout: 15), "the form closes")
        }
        // (the book is not given at launch: a launch value cannot be changed afterwards)
        book("Calendar")
        make("New event", "eventTitle", "Exam\n")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reminder'")).firstMatch.tap()
        let onDay = app.buttons["On the day"].firstMatch
        XCTAssertTrue(onDay.waitForExistence(timeout: 10))
        onDay.tap()
        Self.shot(app, "life-event")
        save()
        Self.shot(app, "life-month")
        for view in ["Year", "Week", "Day"] {
            app.buttons[view].firstMatch.tap()
            sleep(1)
            Self.shot(app, "life-" + view.lowercased())
        }
        book("Habit Tracker")
        make("New habit", "habitName", "Walk\n")
        save()
        let check = app.buttons["Not done: Walk"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 15), "the habit is due today")
        check.tap()
        Self.shot(app, "life-habits")
        book("Goals")
        make("New goal", "goalTitle", "Learn\n")
        save()
        XCTAssertTrue(app.staticTexts["Learn"].firstMatch.waitForExistence(timeout: 15))
        Self.shot(app, "life-goals")
        book("Daily Planner")
        XCTAssertTrue(app.buttons["Options for Exam"].firstMatch.waitForExistence(timeout: 15), "the reminder is a main task")
        XCTAssertTrue(app.buttons["Done: Walk"].firstMatch.waitForExistence(timeout: 15), "the habit is there, done")
        Self.shot(app, "life-day-joined")
        book("Memories & Journal")
        let write = app.buttons["journalToday"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        write.tap()
        XCTAssertTrue(app.otherElements["pageCanvas"].waitForExistence(timeout: 20), "a day is an ordinary page")
        XCTAssertTrue(app.buttons["Insert"].firstMatch.exists, "with the page tools")
        sleep(2)
        Self.shot(app, "life-journal")
        app.buttons["All days"].firstMatch.tap()
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        Self.shot(app, "life-journal-list")
        book("Dashboard")
        XCTAssertTrue(app.buttons["Open today's entry"].firstMatch.waitForExistence(timeout: 15), "the entry was saved")
        Self.shot(app, "life-dashboard-full")
        book("Weekly Review")
        XCTAssertTrue(app.staticTexts["Still open"].firstMatch.waitForExistence(timeout: 15))
        Self.shot(app, "life-review")
        let bags = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test bag'")).firstMatch
        if !bags.exists { panes() }
        XCTAssertFalse(app.buttons.matching(identifier: "lifeBag").count > 1, "one Life bag")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test bag'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Test page"].firstMatch.waitForExistence(timeout: 15))
    }

    /// Records of the first version are turned over when the app starts: planner, habits and the journal with its photo.
    func testOldLife() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-uitest-oldlife", "-ui.nav", "all"])
        let life = app.buttons["lifeBag"].firstMatch
        XCTAssertTrue(life.waitForExistence(timeout: 30))
        life.tap()
        app.buttons["Daily Planner"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Options for Old task"].firstMatch.waitForExistence(timeout: 20), "the task is there")
        XCTAssertTrue(app.buttons["Done: Old habit"].firstMatch.waitForExistence(timeout: 10), "the habit is done today")
        Self.shot(app, "old-planner")
        app.buttons["Memories & Journal"].firstMatch.tap()
        let write = app.buttons["journalToday"].firstMatch
        XCTAssertTrue(write.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Old day'")).firstMatch.waitForExistence(timeout: 20), "its words are in the list")
        Self.shot(app, "old-journal-list")
        write.tap()
        XCTAssertTrue(app.otherElements["pageCanvas"].waitForExistence(timeout: 20))
        sleep(3)
        Self.shot(app, "old-journal-page")
        app.buttons["Show bags, books and pages"].firstMatch.tap()
        let bag = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Test bag'")).firstMatch
        XCTAssertTrue(bag.waitForExistence(timeout: 10))
        bag.tap()
        XCTAssertTrue(app.staticTexts["Test page"].firstMatch.waitForExistence(timeout: 15))
    }

    /// Another bag brings its own page at once, and the page you left comes back with its bag.
    func testBagBringsItsPage() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-uitest-bags", "-ui.nav", "all"])
        let field = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        field.tap()
        let canvas = app.otherElements["pageCanvas"]
        func strokes(_ n: Int) {
            expectation(for: NSPredicate(format: "value == %@", "\(n) strokes"), evaluatedWith: canvas)
            waitForExpectations(timeout: 20)
        }
        strokes(2)
        func bag(_ name: String) {
            let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
            if !row.exists { app.buttons["Show bags, books and pages"].firstMatch.tap() }
            XCTAssertTrue(row.waitForExistence(timeout: 10), name)
            row.tap()
        }
        bag("Second bag")
        strokes(0)
        Self.shot(app, "second-bag")
        bag("Test bag")
        strokes(2)
        bag("Empty bag")
        XCTAssertTrue(canvas.waitForNonExistence(timeout: 10), "an empty bag shows no page of another one")
    }

    /// The small window: opens, shows another place when its pointer is dragged, is moved, sized and closed.
    func testSmallWindow() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30))
        page.tap()
        XCTAssertTrue(app.otherElements["pageCanvas"].waitForExistence(timeout: 15))
        app.buttons["Draw"].firstMatch.tap()
        let tool = app.buttons["Small window"].firstMatch
        tool.tap()
        func part(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
        let pointer = part("peekPointer"), bar = part("peekBar"), grip = part("peekGrip")
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        sleep(2)
        Self.shot(app, "peek-open")
        func drag(_ e: XCUIElement, _ dx: CGFloat, _ dy: CGFloat) {
            let c = e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            c.press(forDuration: 0.1, thenDragTo: c.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: 200, thenHoldForDuration: 0.2)
            sleep(1)
        }
        let p = pointer.frame
        drag(pointer, -120, -150)
        XCTAssertEqual(pointer.frame.midX, p.midX - 120, accuracy: 15)
        XCTAssertEqual(pointer.frame.midY, p.midY - 150, accuracy: 15)
        Self.shot(app, "peek-pointed")
        let b = bar.frame, g = grip.frame
        drag(bar, -200, 180)
        XCTAssertEqual(bar.frame.midX, b.midX - 200, accuracy: 15)
        XCTAssertEqual(grip.frame.midY, g.midY + 180, accuracy: 15)
        drag(grip, 90, 60)
        XCTAssertEqual(bar.frame.width, b.width + 90, accuracy: 15)
        Self.shot(app, "peek-moved")
        app.buttons["Close small window"].firstMatch.tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertFalse(tool.isSelected)
    }

    /// The title box: what the app does while it is open, and whether the keys arrive ("TITLE" in the log).
    func testTitleKeysA() throws { try titleKeys() }
    func testTitleKeysB() throws { try titleKeys() }

    private func titleKeys() throws {
        executionTimeAllowance = 700
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"]
        XCTAssertTrue(page.waitForExistence(timeout: 30))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 20)
        sleep(5)
        let sum = app.otherElements["costSum"].firstMatch, perf = app.buttons["perfMeter"].firstMatch
        func say(_ s: String) { XCTContext.runActivity(named: "TITLE error-free \(s)") { _ in } }
        func busy(_ what: String) {
            let a = sum.value as? String ?? "?"
            sleep(6)
            say("\(what), 6 s: \(a) -> \(sum.value as? String ?? "?"); \(perf.value as? String ?? "?")")
        }
        busy("before")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 200, dy: 95)).tap()
        let field = app.textFields["Page title"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        busy("box open")
        field.tap()
        XCTAssertTrue(app.keyboards.keys.firstMatch.waitForExistence(timeout: 20))
        sleep(3)
        if app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Speed up your typing'")).firstMatch.exists {
            say("introduction shown")
            app.buttons["Continue"].firstMatch.tap()
            sleep(3)
        }
        busy("keyboard open")
        for i in 1...4 {
            guard field.exists else { break }
            field.typeText("\(i)")
            sleep(2)
            say("typed \(i): '\(field.exists ? field.value as? String ?? "?" : "closed")'")
        }
        if field.exists { field.typeText("\n"); sleep(3) }
        say("return: \(field.exists ? "still open" : "closed"); \(perf.value as? String ?? "?")")
        Self.shot(app, "title-keys")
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

        // the page title at the top of the page: tap it and type, like the web app
        // (the test page has its A4 guides on, so the title sits a little further in, like on the web)
        Self.resetMeters(app)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 200, dy: 95)).tap()
        let titleField = app.textFields["Page title"]
        if !titleField.waitForExistence(timeout: 20) {
            print("TREE: " + app.debugDescription.split(separator: "\n").filter { $0.contains("TextField") || $0.contains("pageCanvas") || $0.contains("Page title") }.joined(separator: " | "))
        }
        XCTAssertTrue(titleField.exists, "tapping the title area opens the title for typing")
        titleField.tap()
        Self.keyboardReady(app)
        // the box starts with the page's title ("Test page"): clear it, then type
        titleField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        XCTAssertTrue(Self.says(titleField) { !$0.contains("Test") }, "the title can be deleted")
        titleField.typeText("Lecture 1")
        XCTAssertTrue(Self.says(titleField) { $0 == "Lecture 1" }, "the title can be typed")
        let renamed = Date()
        titleField.typeText("\n")
        let listed = app.staticTexts["Lecture 1"].waitForExistence(timeout: 20)
        if !listed {
            // what is there instead: the box still open, or another title
            let box = titleField.exists ? "box open: '\(titleField.value as? String ?? "?")', keyboard \(app.keyboards.firstMatch.exists)" : "box closed"
            let texts = app.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label).joined(separator: " | ")
            XCTContext.runActivity(named: "TITLE error-free \(box); texts: \(texts)") { _ in }
            Self.shot(app, "title-missing")
        }
        XCTAssertTrue(listed, "the new title shows in the pages list")
        Self.meters(app, "title shows in the list after \(Int(Date().timeIntervalSince(renamed) * 1000)) ms")
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        Self.shot(app, "title")

        // let a finger draw (the simulator has no Apple Pencil) and write a line
        // (a retry starts on the tab the last try ended on)
        app.buttons["Draw"].tap()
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
        shapeTool.tap()
        let line = app.buttons["Line"]
        XCTAssertTrue(line.waitForExistence(timeout: 5))
        line.tap() // (the app remembers the last shape, also from an earlier try)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        expectation(for: NSPredicate(format: "value == %@", "3 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        shapeTool.tap()
        let rect = app.buttons["Rectangle"]
        XCTAssertTrue(rect.waitForExistence(timeout: 5), "tapping Shape again shows the shapes")
        let perfect = app.switches["Perfect shapes"]
        XCTAssertTrue(perfect.exists, "the perfect shapes switch is there")
        XCTAssertEqual(perfect.value as? String, "0", "and it is off at first")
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

        // a highlighter stroke: kept (and undoable) like any stroke, drawn in the highlight layer
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.62))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.62)))
        expectation(for: NSPredicate(format: "value == %@", "3 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.64)))
        expectation(for: NSPredicate(format: "value == %@", "4 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        Self.shot(app, "highlighter")
        app.buttons["Undo"].firstMatch.tap()
        app.buttons["Undo"].firstMatch.tap()
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        app.buttons["Pen 1"].tap()

        // the View tab changes the paper and the ink stays
        app.buttons["View"].tap()
        let guides = app.buttons["A4 guides"]
        XCTAssertTrue(guides.waitForExistence(timeout: 5))
        guides.tap()
        app.buttons["Zoom out"].tap()
        sleep(2)
        XCTAssertEqual(canvas.value as? String, "2 strokes")

        // rule lines and page colour, like the web app's
        app.buttons["Rule lines"].tap()
        let smallGrid = app.buttons["Small grid"]
        XCTAssertTrue(smallGrid.waitForExistence(timeout: 5), "the rule lines window shows the styles")
        smallGrid.tap()
        app.buttons["Green lines"].tap()
        Self.shot(app, "rule-lines")
        let makeDefault = app.buttons["Always create pages like this"]
        XCTAssertTrue(makeDefault.exists)
        makeDefault.tap()
        XCTAssertTrue(app.buttons["New pages will start like this"].waitForExistence(timeout: 5))
        Self.closePopover(app)
        app.buttons["Page colour"].tap()
        let navy = app.buttons["Page colour #0f1b2d"]
        XCTAssertTrue(navy.waitForExistence(timeout: 5), "the page colour window shows the colours")
        navy.tap()
        Self.shot(app, "page-colour")
        app.buttons["No colour"].tap()
        Self.closePopover(app)
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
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

        // the three looks, chosen in Settings
        func look(_ mode: String) {
            Self.resetMeters(app)
            let start = Date()
            app.buttons["Settings"].tap()
            let card = app.buttons[mode].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10), "Settings shows the \(mode) look")
            Self.meters(app, "settings open after \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            let picked = Date()
            card.tap()
            Self.shot(app, "settings-" + mode)
            Self.meters(app, "\(mode) look applied, \(Int(Date().timeIntervalSince(picked) * 1000)) ms with the picture")
            app.buttons["Done"].tap()
            XCTAssertTrue(canvas.waitForExistence(timeout: 10))
            sleep(1)
            Self.shot(app, mode)
        }
        // split view: the next page (the PDF) opens on the right; swap the sides and back, then close
        app.buttons["View"].tap()
        let splitButton = app.buttons["Split view"]
        XCTAssertTrue(splitButton.waitForExistence(timeout: 5))
        splitButton.tap()
        let closeSplit = app.buttons["Close split view"]
        XCTAssertTrue(closeSplit.waitForExistence(timeout: 10), "a second page opens on the right")
        XCTAssertTrue(app.buttons["pdfPagePill"].waitForExistence(timeout: 15), "the next page, the PDF, is on the right")
        XCTAssertEqual(app.otherElements.matching(identifier: "pageCanvas").count, 2, "two pages side by side")
        Self.shot(app, "split")
        app.buttons["Swap sides"].tap()
        sleep(2)
        Self.shot(app, "split-swapped")
        app.buttons["Swap sides"].tap()
        sleep(1)
        closeSplit.tap()
        expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: app.otherElements.matching(identifier: "pageCanvas"))
        waitForExpectations(timeout: 10)

        look("Light")
        look("Black & grey")

        // the panes, like OneNote: hide all, show only sections and pages, then all three columns
        let hide = app.buttons["Hide side panes"]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        hide.tap()
        let showAll = app.buttons["Show bags, books and pages"]
        XCTAssertTrue(showAll.waitForExistence(timeout: 5), "the < button appears on the page")
        Self.shot(app, "panes-hidden")
        app.buttons["Show sections and pages"].tap()
        let back = app.buttons["Show bags and books"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "only sections and pages, with a way back")
        Self.shot(app, "panes-pages")
        back.tap()
        XCTAssertTrue(app.staticTexts["Test bag"].waitForExistence(timeout: 5), "all three columns again")
        XCTAssertTrue(app.staticTexts["Test book"].exists)
        Self.shot(app, "panes-all")
        // picking a page steps the columns aside so the page is free to write on
        app.staticTexts["Lecture 1"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        look("Dark")
    }

    /// A picture of every look with pictures, with its panes and tools in reach.
    func testLooksA() throws { try looks(["cockpit", "observatory", "circuit", "reactor", "autumn"]) }
    func testLooksB() throws { try looks(["wood", "blackhole", "coder", "rain"]) }
    func testLooksC() throws { try looks(["shuttle", "shuttleDark", "japan", "japanNight"]) }

    func testLooksD() throws { try looks(["pine", "moon", "village", "blossom"], landscape: true) }

    private func looks(_ names: [String], landscape: Bool = false) throws {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        for look in names {
            let app = XCUIApplication()
            app.launchArguments = ["-theme.mode", look, "-uitest"]
            app.launch()
            _ = app.wait(for: .runningForeground, timeout: 90)
            let page = app.staticTexts["Test page"].firstMatch
            XCTAssertTrue(page.waitForExistence(timeout: 30), "\(look): the pages are listed")
            page.tap()
            XCTAssertTrue(app.otherElements["pageCanvas"].waitForExistence(timeout: 15), "\(look): the page opens")
            sleep(2)
            Self.shot(app, "look-" + look)
            XCTAssertTrue(app.buttons["New section"].isHittable && app.buttons["New PDF page"].isHittable, "\(look): the buttons under the pages")
            XCTAssertTrue(app.buttons["Settings"].isHittable && app.buttons["Draw"].isHittable, "\(look): the top bar")
        }
    }

    /// The space look: every part is there and works inside its frames.
    func testSpaceLook() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        // (a retry starts with the panes as the last try left them)
        let showPages = app.buttons["Show sections and pages"]
        if showPages.waitForExistence(timeout: 5) { showPages.tap() }
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        func pick(_ look: String) {
            app.buttons["View"].tap()
            let theme = app.buttons["Theme"]
            XCTAssertTrue(theme.waitForExistence(timeout: 5))
            theme.tap()
            if look != "Dark" { app.buttons["With pictures"].tap() }
            let item = app.buttons[look].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.tap()
            XCTAssertTrue(canvas.waitForExistence(timeout: 10))
            app.buttons["Draw"].tap()
            sleep(1)
        }
        pick("Space station")
        let finger = app.buttons["Finger draws"]
        if !finger.isSelected { finger.tap() }
        let start = Int((canvas.value as? String ?? "").prefix { $0.isNumber }) ?? 0
        app.buttons["Pen 1"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.8))
            .press(forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        expectation(for: NSPredicate(format: "value BEGINSWITH %@", "\(start + 1) strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(app.buttons["New section"].isHittable && app.buttons["New PDF page"].isHittable)
        Self.shot(app, "space")
        app.buttons["Show bags and books"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Test bag"].waitForExistence(timeout: 5))
        Self.shot(app, "space-all")
        app.staticTexts["Test page"].firstMatch.tap()
        app.buttons["Hide side panes"].tap()
        sleep(1)
        Self.shot(app, "space-page")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        Self.shot(app, "space-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(5) // (a tap while the screen still turns lands somewhere else)
        app.buttons["Show sections and pages"].tap()
        pick("Dark")
    }

    /// A picture dragged over the edge of the page stays behind the frame: the parts of the app around it look as before.
    func testPictureStaysInside() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        app.buttons["Insert"].tap()
        let open = app.buttons["Templates"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let plane = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Coordinate plane'")).firstMatch
        XCTAssertTrue(plane.waitForExistence(timeout: 10))
        plane.tap()
        XCTAssertTrue(app.buttons["Rotate right"].waitForExistence(timeout: 10), "it is chosen, with its frame and buttons")
        sleep(2)
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        /// how much of the strips above and left of the page looks different
        func changed(_ a: XCUIScreenshot, _ b: XCUIScreenshot) -> Double {
            let f = canvas.frame, all = app.frame
            let strips = [CGRect(x: f.minX, y: f.minY - 60, width: f.width, height: 56), CGRect(x: f.minX - 60, y: f.minY, width: 56, height: f.height * 0.8)]
            func dots(_ s: XCUIScreenshot, _ r: CGRect) -> [UInt8] {
                let w = Int(r.width), h = Int(r.height)
                var px = [UInt8](repeating: 0, count: w * h * 4)
                let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let img = UIGraphicsImageRenderer(size: all.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
                    .image { _ in s.image.draw(in: CGRect(origin: .zero, size: all.size)) }
                if let c = img.cgImage?.cropping(to: r) { ctx.draw(c, in: CGRect(x: 0, y: 0, width: w, height: h)) }
                return px
            }
            var off = 0, count = 0
            for r in strips where r.minX >= 0 && r.minY >= 0 {
                let p = dots(a, r), q = dots(b, r)
                count += p.count
                off += zip(p, q).filter { abs(Int($0) - Int($1)) > 24 }.count
            }
            return Double(off) / Double(max(count, 1))
        }
        let before = app.screenshot()
        at(0.5, 0.5).press(forDuration: 0.1, thenDragTo: at(0.04, 0.06))
        sleep(2)
        Self.shot(app, "picture-edge")
        XCTAssertLessThan(changed(before, app.screenshot()), 0.004, "nothing of the picture shows over the ribbon or the lists")

        // the same with a look that has a frame
        app.buttons["View"].tap()
        app.buttons["Theme"].tap()
        app.buttons["With pictures"].tap()
        let look = app.buttons["Space station"].firstMatch
        XCTAssertTrue(look.waitForExistence(timeout: 5))
        look.tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        sleep(2)
        Self.shot(app, "picture-frame")
        app.buttons["View"].tap()
        app.buttons["Theme"].tap()
        app.buttons["Dark"].firstMatch.tap()
    }

    /// Templates like the web app: the library window (categories, search, remove and restore), placing one,
    /// choosing it to turn, move and delete it (with undo), keeping part of the page as your own, and light pages.
    func testTemplates() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"]
        XCTAssertTrue(page.waitForExistence(timeout: 20), "the book pane should list the page")
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        func value(_ v: String, _ why: String = "") {
            expectation(for: NSPredicate(format: "value == %@", v), evaluatedWith: canvas)
            waitForExpectations(timeout: 10)
        }
        value("2 strokes")
        func any(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }

        // the library window: the web's templates, drawn
        app.buttons["Insert"].tap()
        let open = app.buttons["Templates"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        let plane = any("Coordinate plane")
        XCTAssertTrue(plane.waitForExistence(timeout: 10), "Maths & graphs shows its templates")
        sleep(2)
        Self.shot(app, "templates-maths")
        app.buttons["ESP & boards"].tap()
        XCTAssertTrue(any("ESP32 DevKit (30 pins)").waitForExistence(timeout: 5), "the boards show")
        sleep(2)
        Self.shot(app, "templates-esp")
        app.buttons["Logic gates"].tap()
        sleep(2)
        Self.shot(app, "templates-gates")

        // search
        let search = app.textFields["Search templates"]
        search.tap()
        search.typeText("K-map\n")
        XCTAssertTrue(any("K-map · 4 variables").waitForExistence(timeout: 5), "search finds templates in every category")
        XCTAssertFalse(any("AND gate").exists)
        Self.shot(app, "templates-search")

        // press and hold to choose, remove it, then restore it from Removed (a category clears the search)
        app.buttons["K-maps & tables"].tap()
        let k2 = any("K-map · 2 variables")
        XCTAssertTrue(k2.waitForExistence(timeout: 5))
        k2.press(forDuration: 1.2)
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5), "holding a card starts choosing")
        Self.shot(app, "templates-select")
        app.buttons["Remove"].firstMatch.tap()
        let confirm = app.alerts.buttons["Remove"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let removed = app.buttons["Removed · 1"]
        XCTAssertTrue(removed.waitForExistence(timeout: 5), "removed templates are kept under Removed")
        XCTAssertFalse(k2.exists)
        removed.tap()
        let restore = app.buttons["Restore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(k2.waitForExistence(timeout: 5), "restored")

        // place one: it goes in the middle of the screen
        app.buttons["Maths & graphs"].tap()
        XCTAssertTrue(plane.waitForExistence(timeout: 5))
        plane.tap()
        value("2 strokes, 1 picture")
        sleep(1)
        Self.shot(app, "template-placed")

        // a finger tap chooses it: turn it, undo; delete it, undo
        let middle = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.tap()
        let turn = app.buttons["Rotate right"]
        XCTAssertTrue(turn.waitForExistence(timeout: 5), "tapping a template chooses it")
        XCTAssertFalse(app.menuItems["Insert Space"].exists || app.buttons["Insert Space"].exists, "no menu of the system on a picture tap")
        Self.shot(app, "template-chosen")
        turn.tap()
        sleep(1)
        Self.shot(app, "template-turned")
        let undo = app.buttons["Undo"].firstMatch
        undo.tap()
        app.buttons["Delete picture"].tap()
        value("2 strokes")
        undo.tap()
        value("2 strokes, 1 picture")
        // drag it a little, then let it go
        middle.tap()
        XCTAssertTrue(app.buttons["Lock picture"].waitForExistence(timeout: 5))
        middle.press(forDuration: 0.3, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.58)))
        sleep(1)
        Self.shot(app, "template-moved")
        app.buttons["Done with picture"].tap()
        XCTAssertFalse(app.buttons["Rotate right"].exists)

        // your own template: draw a box around the writing and name it
        open.tap()
        app.buttons["My templates"].tap()
        let new = any("New from the page")
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        XCTAssertTrue(app.staticTexts["Draw a box around what you want to keep as a template"].waitForExistence(timeout: 5))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.22))
            .press(forDuration: 0.3, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.96)))
        let name = app.alerts["Name this template"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "after the box it asks for a name")
        name.textFields.firstMatch.typeText("Ohm notes")
        name.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Saved to My templates — Insert › Templates"].waitForExistence(timeout: 5))
        open.tap()
        let mine = any("Ohm notes")
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "it is in My templates")
        sleep(2)
        Self.shot(app, "my-templates")
        mine.tap()
        value("2 strokes, 2 pictures")
        sleep(1)
        Self.shot(app, "my-template-placed")

        // on a light page the templates turn dark (unless they have real colours), like the web
        app.buttons["Settings"].tap()
        let light = app.buttons["Light"].firstMatch
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        light.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(canvas.waitForExistence(timeout: 10))
        sleep(2)
        Self.shot(app, "templates-light")
        app.buttons["Settings"].tap()
        app.buttons["Dark"].firstMatch.tap()
        app.buttons["Done"].tap()
    }

    /// Close an open popover without touching the page under it (a stray tap there would write a dot):
    /// tap iOS's own "tap outside" area near the corner, only if a popover is open.
    static func closePopover(_ app: XCUIApplication) {
        let region = app.otherElements["PopoverDismissRegion"].firstMatch
        if region.waitForExistence(timeout: 2) {
            region.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.97)).tap()
        } else if app.popovers.firstMatch.exists {
            app.popovers.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: -0.5, dy: 0.5)).tap()
        } else {
            return
        }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.popovers.firstMatch)
        _ = XCTWaiter.wait(for: [gone], timeout: 3)
    }

    /// Start the freeze meter and the step timings again (hidden buttons in test mode).
    static func resetMeters(_ app: XCUIApplication) {
        let m = app.buttons["stallMeter"].firstMatch
        if m.exists { m.tap() }
    }

    /// Print the longest freeze and the app's own step timings since `resetMeters`.
    static func meters(_ app: XCUIApplication, _ why: String) {
        sleep(1) // the meters update 5 times a second
        let stall = app.buttons["stallMeter"].firstMatch.value as? String ?? "?"
        let perf = app.buttons["perfMeter"].firstMatch.value as? String ?? "?"
        print("TEST METER \(why): \(stall) · \(perf)")
    }

    /// A small JPEG of the screen in the log, so the look can be checked from the CI log.
    static func shot(_ app: XCUIApplication, _ name: String) {
        let full = app.screenshot()
        let a = XCTAttachment(screenshot: full)
        a.name = name
        a.lifetime = .keepAlways
        XCTContext.runActivity(named: "screenshot " + name) { $0.add(a) }
        let img = full.image
        let w: CGFloat = 900
        let size = CGSize(width: w, height: (img.size.height * w / max(img.size.width, 1)).rounded())
        let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.62) else { return }
        let b64 = data.base64EncodedString()
        var i = 0, n = 0
        while i < b64.count {
            let start = b64.index(b64.startIndex, offsetBy: i), end = b64.index(start, offsetBy: min(6000, b64.count - i))
            print("SHOT|\(name)|\(n)|\(b64[start..<end])")
            i += 6000; n += 1
        }
    }

    /// A well-used page (4 A4 sheets of handwriting, A4 guides on) stays smooth: zooming, scrolling and
    /// writing never block the screen. The stall numbers are printed as "BUSY STALL" lines to compare runs.
    func testBusyPageStaysSmooth() throws {
        // the CI simulator draws without a graphics card: give up after 5 minutes instead of holding up the run
        executionTimeAllowance = 300
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()

        let section = app.staticTexts["Busy week"]
        XCTAssertTrue(section.waitForExistence(timeout: 20), "the book pane should list the busy section")
        // sections open and close with a tap: only tap it when its pages are not showing
        let item = app.staticTexts["Busy page"]
        if !item.waitForExistence(timeout: 5) { section.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 10), "the busy section should list its page")
        let opened = Date()
        item.tap()

        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15), "the page canvas should appear")
        expectation(for: NSPredicate(format: "value ENDSWITH ' strokes' AND NOT (value BEGINSWITH '0 ')"), evaluatedWith: canvas)
        waitForExpectations(timeout: 30)
        let strokes = Int((canvas.value as? String ?? "").components(separatedBy: " ").first ?? "") ?? 0
        print("BUSY STALL: page with \(strokes) strokes open after \(Int(Date().timeIntervalSince(opened) * 1000)) ms (includes UI test overhead)")
        XCTAssertGreaterThan(strokes, 800, "the busy page has its handwriting")

        let meter = app.buttons["stallMeter"].firstMatch
        XCTAssertTrue(meter.waitForExistence(timeout: 5), "the stall meter is there in test mode")
        // the longest time each of the app's own heavy steps took (starts again with the stall meter)
        let perf = app.buttons["perfMeter"].firstMatch
        func stall(_ why: String) -> Int {
            sleep(1) // the meter updates 5 times a second
            let ms = Int((meter.value as? String ?? "").components(separatedBy: "stall ").last ?? "") ?? -1
            print("BUSY STALL \(why): \(ms) ms")
            print("BUSY PERF \(why): \(perf.value as? String ?? "?")")
            return ms
        }
        _ = stall("opening")
        Self.shot(app, "busy page")

        // zoom in and out, and scroll around the sheets (the finger scrolls while finger drawing is off)
        meter.tap()
        print("BUSY STEP: zoom in")
        canvas.pinch(withScale: 2.5, velocity: 1.5)
        Self.shot(app, "busy zoomed in")
        print("BUSY STEP: scroll")
        canvas.swipeUp(); canvas.swipeLeft()
        print("BUSY STEP: zoom out")
        canvas.pinch(withScale: 0.4, velocity: -1.5)
        // (the CI simulator is slow; a real freeze is seconds)
        XCTAssertLessThan(stall("zoom and scroll"), 2000, "zooming and scrolling must not freeze the page")
        Self.shot(app, "busy zoomed out")

        // write a few lines: each one is checked, saved and its highlights refreshed
        print("BUSY STEP: write")
        app.buttons["Draw"].tap()
        let finger = app.buttons["Finger draws"]
        XCTAssertTrue(finger.waitForExistence(timeout: 5), "the Draw tab should be open")
        finger.tap()
        expectation(for: NSPredicate(format: "label == %@", "Page, finger drawing"), evaluatedWith: canvas)
        waitForExpectations(timeout: 5)
        meter.tap()
        for k in 0..<5 {
            let y = 0.3 + Double(k) * 0.08
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y))
                .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y + 0.03)))
        }
        expectation(for: NSPredicate(format: "value == %@", "\(strokes + 5) strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        sleep(5) // the page saves 2 to 4 s after the last stroke
        XCTAssertLessThan(stall("writing and saving"), 2000, "writing and saving must not freeze the page")
        Self.shot(app, "busy written")

        finger.tap()
        expectation(for: NSPredicate(format: "label == %@", "Page"), evaluatedWith: canvas)
        waitForExpectations(timeout: 5)
    }

    /// What each thing you do costs the processor (printed as "COST"), on a plain look and on a picture look.
    func testCostPlain() throws { try cost([]) }
    func testCostLook() throws { try cost(["-theme.mode", "space"]) }

    /// Long lines, scrolls and zooms one after another, to see where the time goes (`profile` in the quick check).
    func testProfile() throws {
        executionTimeAllowance = 900
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-theme.mode", "space"])
        let section = app.staticTexts["Busy week"], item = app.staticTexts["Busy page"]
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        if !item.waitForExistence(timeout: 5) { section.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        let canvas = app.otherElements["pageCanvas"]
        expectation(for: NSPredicate(format: "value ENDSWITH ' strokes' AND NOT (value BEGINSWITH '0 ')"), evaluatedWith: canvas)
        waitForExpectations(timeout: 30)
        app.buttons["Draw"].firstMatch.tap()
        app.buttons["Finger draws"].firstMatch.tap()
        let perf = app.buttons["perfMeter"].firstMatch, f = canvas.frame, zero = app.coordinate(withNormalizedOffset: .zero)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { zero.withOffset(CGVector(dx: f.minX + f.width * x, dy: f.minY + f.height * y)) }
        func say(_ name: String) {
            sleep(1)
            let v = (perf.value as? String ?? "").components(separatedBy: " · ").filter { $0.contains("Σ") || $0.contains("×") }.joined(separator: " · ")
            XCTContext.runActivity(named: "PROFILE error-free \(name): \(v)") { _ in }
            app.buttons["stallMeter"].firstMatch.tap()
        }
        say("before")
        let sampler = app.buttons["sampler"].firstMatch
        func saw(_ name: String) {
            sampler.tap()
            sleep(2)
            let v = sampler.value as? String ?? ""
            XCTContext.runActivity(named: "SAW error-free \(name): \(v)") { _ in }
        }
        sampler.tap()
        // a slow line, back and forth: seconds with the pen down
        for i in 0..<5 {
            at(0.1, 0.3 + CGFloat(i) * 0.05).press(forDuration: 0.02, thenDragTo: at(0.85, 0.32 + CGFloat(i) * 0.05), withVelocity: 120, thenHoldForDuration: 0)
        }
        saw("slow lines")
        say("slow lines")
        app.buttons["Finger draws"].firstMatch.tap()
        sampler.tap()
        for i in 0..<5 {
            let a = at(0.5, i % 2 == 0 ? 0.85 : 0.15), b = at(0.5, i % 2 == 0 ? 0.15 : 0.85)
            a.press(forDuration: 0.02, thenDragTo: b, withVelocity: 200, thenHoldForDuration: 0)
        }
        saw("slow scrolls")
        say("slow scrolls")
        sampler.tap()
        for i in 0..<6 { canvas.pinch(withScale: i % 2 == 0 ? 1.8 : 0.55, velocity: i % 2 == 0 ? 0.6 : -0.6) }
        saw("slow zooms")
        say("slow zooms")
        // every zoom ends sharp and without holes
        Self.shot(app, "zoomed-back")
        canvas.pinch(withScale: 2.2, velocity: 2)
        sleep(2)
        Self.shot(app, "zoomed-in")
        canvas.pinch(withScale: 0.3, velocity: -2)
        sleep(2)
        Self.shot(app, "zoomed-out")
    }

    private func cost(_ look: [String]) throws {
        executionTimeAllowance = 900
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(look)
        let section = app.staticTexts["Busy week"], item = app.staticTexts["Busy page"]
        XCTAssertTrue(section.waitForExistence(timeout: 30))
        if !item.waitForExistence(timeout: 5) { section.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        let canvas = app.otherElements["pageCanvas"]
        expectation(for: NSPredicate(format: "value ENDSWITH ' strokes' AND NOT (value BEGINSWITH '0 ')"), evaluatedWith: canvas)
        waitForExpectations(timeout: 30)
        app.buttons["Draw"].firstMatch.tap()
        app.buttons["Finger draws"].firstMatch.tap()
        sleep(8)
        let f = canvas.frame, meter = app.buttons["costMeter"].firstMatch, m = meter.frame
        let zero = app.coordinate(withNormalizedOffset: .zero)
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { zero.withOffset(CGVector(dx: f.minX + f.width * x, dy: f.minY + f.height * y)) }
        func phase(_ name: String, _ body: () -> Void) {
            zero.withOffset(CGVector(dx: m.midX, dy: m.midY)).tap()
            body()
            sleep(5) // with the drawing and saving that follow
            zero.withOffset(CGVector(dx: m.midX, dy: m.midY)).tap()
            let v = meter.value as? String ?? ""
            XCTContext.runActivity(named: "COST error-free \(name): \(v)") { _ in }
        }
        func lines(_ y: CGFloat) {
            for i in 0..<8 {
                let x = 0.15 + CGFloat(i) * 0.07
                at(x, y).press(forDuration: 0.02, thenDragTo: at(x + 0.12, y + 0.05), withVelocity: .default, thenHoldForDuration: 0)
            }
        }
        phase("rest, 5 s") {}
        phase("8 taps on nothing") { for _ in 0..<8 { zero.withOffset(CGVector(dx: f.midX, dy: 4)).tap() } }
        app.buttons["Pen 1"].firstMatch.tap()
        phase("8 lines") { lines(0.4) }
        app.buttons["Highlighter 1"].firstMatch.tap()
        phase("8 highlights") { lines(0.55) }
        app.buttons["Eraser"].firstMatch.tap()
        phase("8 times erased") { lines(0.55) }
        phase("8 times undone") {
            let u = app.buttons["Undo"].firstMatch.frame
            for _ in 0..<8 { zero.withOffset(CGVector(dx: u.midX, dy: u.midY)).tap() }
        }
        app.buttons["Finger draws"].firstMatch.tap()
        phase("8 scrolls") { for i in 0..<8 { if i % 2 == 0 { canvas.swipeUp() } else { canvas.swipeDown() } } }
        phase("6 zooms") { for i in 0..<6 { canvas.pinch(withScale: i % 2 == 0 ? 1.6 : 0.62, velocity: i % 2 == 0 ? 1.5 : -1.5) } }
        Self.shot(app, "cost")
    }

    /// Writing leaves the page alone: a stroke is put on the piece of the page it is on, and nothing else is drawn
    /// again. One Undo is still one stroke. The processor time is printed ("LIGHT"). And the six ways to hold a pen can be chosen.
    func testWritingIsLight() throws {
        executionTimeAllowance = 400
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let section = app.staticTexts["Busy week"], item = app.staticTexts["Busy page"]
        XCTAssertTrue(section.waitForExistence(timeout: 20))
        if !item.waitForExistence(timeout: 5) { section.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.tap()
        let canvas = app.otherElements["pageCanvas"]
        expectation(for: NSPredicate(format: "value ENDSWITH ' strokes' AND NOT (value BEGINSWITH '0 ')"), evaluatedWith: canvas)
        waitForExpectations(timeout: 30)
        let strokes = Int((canvas.value as? String ?? "").components(separatedBy: " ").first ?? "") ?? 0
        sleep(5)
        // the page writes 40 strokes by itself, at a hand's speed
        app.buttons["writeBench"].firstMatch.tap()
        sleep(32) // (asking the app about its state is work for it too)
        let perf = app.buttons["perfMeter"].firstMatch
        expectation(for: NSPredicate(format: "value CONTAINS 'bench: done'"), evaluatedWith: perf)
        waitForExpectations(timeout: 240)
        let all = perf.value as? String ?? ""
        XCTContext.runActivity(named: "LIGHT error-free meter: \(all)") { _ in }
        XCTAssertEqual(canvas.value as? String, "\(strokes + 40) strokes")
        func times(_ what: String) -> Int {
            guard let r = all.range(of: what + " ×") else { return 0 }
            return Int(all[r.upperBound...].prefix { $0.isNumber }) ?? 0
        }
        XCTAssertLessThanOrEqual(times("ink: tiles drawn"), 4, "the page is not drawn again because you write")
        XCTAssertTrue((40...160).contains(times("ink: strokes put on tiles")), all)
        Self.shot(app, "written")
        // the pen is up: the page scrolls and zooms again
        canvas.swipeUp()
        canvas.pinch(withScale: 1.3, velocity: 1)
        sleep(2)
        let moved = perf.value as? String ?? ""
        XCTAssertTrue(moved.contains("palm: page moves"), moved)
        XCTAssertFalse(moved.contains("palm: page held"), moved)
        Self.shot(app, "moved")
        app.buttons["Undo"].firstMatch.tap()
        expectation(for: NSPredicate(format: "value == %@", "\(strokes + 39) strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        app.buttons["Undo"].firstMatch.tap()
        expectation(for: NSPredicate(format: "value == %@", "\(strokes + 38) strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        app.buttons["Redo"].firstMatch.tap()
        expectation(for: NSPredicate(format: "value == %@", "\(strokes + 39) strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        Self.shot(app, "undone")
        // how the pen is held
        app.buttons["Settings"].firstMatch.tap()
        let left = app.buttons["Left hand, wrist to the side"].firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        left.tap()
        XCTAssertTrue(left.isSelected)
        sleep(1)
        Self.shot(app, "pen-hold")
        app.buttons["Right hand, wrist below"].firstMatch.tap()
    }

    /// Words in a box are found from any page and the page opens there; folding; the lines begin under the title.
    func testSearch() throws {
        executionTimeAllowance = 400
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-uitest-pictures"])
        let test = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(test.waitForExistence(timeout: 20))
        // folding hides a section's pages, on this iPad only
        app.staticTexts["Week 1"].firstMatch.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: test)
        waitForExpectations(timeout: 10)
        app.buttons["Search"].firstMatch.tap()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        Self.keyboardReady(app)
        field.typeText("ohm")
        let hit = app.buttons.matching(identifier: "searchHit").firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20), "the words of a box are found")
        XCTAssertTrue(hit.label.contains("Test page"), hit.label)
        sleep(1)
        Self.shot(app, "search")
        hit.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "2 strokes"), evaluatedWith: canvas)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(test.waitForExistence(timeout: 10), "its section opens again")
        Self.shot(app, "search-opened")
        let long = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A long title'")).firstMatch
        if !long.waitForExistence(timeout: 5) { app.staticTexts["Picture week"].firstMatch.tap() }
        XCTAssertTrue(long.waitForExistence(timeout: 10))
        long.tap()
        sleep(4)
        Self.shot(app, "lines-long-title")
    }

    /// Pages opened, swapped and closed side by side, and hundreds of highlights, fast: the app must stay open.
    /// With "zombies" on, using anything that is gone already stops the app at once instead of only now and then.
    func testChurnFindsNothingGone() throws { _ = try churn(["NSZombieEnabled": "YES"]) }

    /// The same without them: memory comes back and closed pages are let go.
    func testChurnGivesMemoryBack() throws {
        let v = try churn([:])
        func number(_ name: String) -> Int { Int(v.components(separatedBy: name + " ").dropFirst().first?.prefix { $0.isNumber } ?? "") ?? -1 }
        let before = number("churn: memory before"), end = number("churn: memory at the end")
        XCTAssertGreaterThan(before, 0)
        XCTAssertLessThan(end - before, 350, "MB more than before")
        XCTAssertLessThanOrEqual(number("churn: page views alive"), 3, "closed pages are let go")
    }

    private func churn(_ env: [String: String]) throws -> String {
        executionTimeAllowance = 700
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-uitest-churn", "-uitest-pictures"]
        app.launchEnvironment = env
        app.launch()
        var last = ""
        for _ in 0..<110 {
            sleep(5)
            guard app.state == .runningForeground else { XCTFail("the app closed by itself; last seen: \(last)"); return last }
            let m = app.buttons["perfMeter"].firstMatch
            if m.exists, let v = m.value as? String { last = v }
            if last.contains("churn: done") { break }
        }
        print("CHURN error-free meter: \(last)")
        XCTAssertTrue(last.contains("churn: done"), "it finishes")
        Self.shot(app, "churned")
        return last
    }

    /// Every size of a pen writes at its own thickness (printed as "TEST METER sizes"; the picture shows them);
    /// the wheel picks thickness and pen; a pen slides along the toolbar.
    func testPenSizes() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        sleep(2)
        app.buttons["Draw"].tap()
        app.buttons["Finger draws"].tap()
        Self.resetMeters(app)
        let pen = app.buttons["Pen 3"]
        pen.tap()
        let shape = app.buttons["Shape"]
        for i in 0..<6 {
            pen.tap()
            let size = app.buttons["Size \(i + 1)"]
            XCTAssertTrue(size.waitForExistence(timeout: 5))
            size.tap()
            Self.closePopover(app)
            // written by hand on the left, the same size as a shape on the right
            let y = 0.4 + Double(i) * 0.07
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: y))
                .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y + 0.03)))
            shape.tap()
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.33, dy: y))
                .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y + 0.03)))
            pen.tap()
        }
        Self.meters(app, "sizes")
        Self.shot(app, "pen-sizes")

        // the wheel: a thickness in the middle, then a pen around it, which gets it
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 2.0)
        let three = app.buttons["wheel.Size 3"]
        XCTAssertTrue(three.waitForExistence(timeout: 5), "the wheel has the thicknesses")
        three.tap()
        XCTAssertTrue(three.isSelected)
        Self.shot(app, "wheel")
        app.buttons["wheel.Pen 3"].tap()
        XCTAssertFalse(three.exists, "the wheel closes after the pen")
        pen.tap()
        let third = app.buttons["Size 3"]
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        XCTAssertTrue(third.isSelected, "the pen has the thickness from the wheel")
        Self.closePopover(app)

        // slide a pen along the toolbar, and back
        XCTAssertEqual(pen.value as? String, "#4f8ff7")
        app.buttons["Pen 1"].press(forDuration: 0.7, thenDragTo: pen)
        expectation(for: NSPredicate(format: "value == 'auto'"), evaluatedWith: pen)
        waitForExpectations(timeout: 5)
        Self.shot(app, "pens-moved")
        pen.press(forDuration: 0.7, thenDragTo: app.buttons["Pen 1"])
        expectation(for: NSPredicate(format: "value == '#4f8ff7'"), evaluatedWith: pen)
        waitForExpectations(timeout: 5)
    }

    /// Choose ink with the lasso and change it; no menu while writing; Type gives a cursor and Paste.
    func testLassoTypeAndPaste() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        func value(_ v: String) {
            expectation(for: NSPredicate(format: "value == %@", v), evaluatedWith: canvas)
            waitForExpectations(timeout: 10)
        }
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        func paste() -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste' AND (elementType == %d OR elementType == %d)",
                                                                XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
        }
        let start = 2
        value("\(start) strokes")
        app.buttons["Draw"].tap()

        // with a pen in hand a finger's tap or press brings no menu
        app.buttons["Pen 1"].tap()
        at(0.5, 0.6).tap()
        at(0.5, 0.7).press(forDuration: 1.0)
        sleep(1)
        XCTAssertFalse(paste().exists, "no Paste while writing")
        XCTAssertFalse(app.menuItems["Select All"].exists || app.buttons["Select All"].exists)

        app.buttons["Finger draws"].tap()
        at(0.3, 0.55).press(forDuration: 0.05, thenDragTo: at(0.6, 0.55))
        value("\(start + 1) strokes")

        // choose it, duplicate, move, recolour, turn
        let lasso = app.buttons["Lasso"]
        lasso.tap()
        at(0.45, 0.55).tap()
        let duplicate = app.buttons["Duplicate"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 5), "a tap with the lasso chooses the stroke")
        sleep(1)
        Self.shot(app, "lasso-chosen")
        duplicate.tap()
        value("\(start + 2) strokes")
        Self.resetMeters(app)
        at(0.46, 0.58).press(forDuration: 0.1, thenDragTo: at(0.5, 0.72))
        value("\(start + 2) strokes")
        XCTAssertTrue(duplicate.exists, "it stays chosen after moving")
        app.buttons["Pen 2"].tap()
        XCTAssertTrue(lasso.isSelected, "the pen recolours the chosen ink instead of starting to write")
        app.buttons["Rotate right"].tap()
        sleep(1)
        Self.meters(app, "lasso")
        Self.shot(app, "lasso-changed")

        // copy, delete, paste on an empty place
        app.buttons["Copy"].tap()
        app.buttons["Delete"].tap()
        value("\(start + 1) strokes")
        XCTAssertFalse(duplicate.exists)
        at(0.8, 0.8).tap()
        XCTAssertTrue(paste().waitForExistence(timeout: 5), "a tap on an empty place offers Paste")
        Self.shot(app, "lasso-paste")
        paste().tap()
        value("\(start + 2) strokes")
        app.buttons["Cut"].tap()
        value("\(start + 1) strokes")

        // Type: a tap gives a cursor; press and hold gives Paste
        app.buttons["Type"].tap()
        at(0.3, 0.8).tap()
        let box = app.textViews["textBox"]
        XCTAssertTrue(box.waitForExistence(timeout: 5), "a tap on an empty place starts typing there")
        Self.keyboardReady(app)
        box.typeText("Hello")
        Self.shot(app, "type-cursor")
        // a tap somewhere else keeps the text and moves the cursor there (the page moved up for the keyboard)
        func boxSays(_ text: String, _ why: String) {
            let e = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", text), object: box)
            XCTAssertEqual(XCTWaiter().wait(for: [e], timeout: 10), .completed, "\(why); it says: \(String(describing: box.value))")
        }
        boxSays("Hello", "the words are in the box")
        let first = box.frame
        at(0.75, 0.25).tap()
        boxSays("", "a tap somewhere else starts a new, empty text there")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: first.minX + 20, dy: first.midY)).tap()
        boxSays("Hello", "the first text was kept, and a tap on it edits it again")
        at(0.75, 0.25).press(forDuration: 1.6)
        XCTAssertTrue(paste().waitForExistence(timeout: 5), "holding the page offers Paste")
        Self.shot(app, "type-paste")
        paste().tap()
        value("\(start + 2) strokes")
    }

    /// Tables and formulas: shown on dark and white pages, typed in, the Table tab, undo, a new table.
    /// The bar between two pages: it follows the finger, and the pages get a new size only twice, not at every move.
    func testSplitBar() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        XCTAssertTrue(app.otherElements["pageCanvas"].waitForExistence(timeout: 15))
        app.buttons["View"].tap()
        app.buttons["Split view"].tap()
        let bar = app.descendants(matching: .any).matching(identifier: "splitBar").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["pdfPagePill"].waitForExistence(timeout: 15))
        sleep(3)
        Self.shot(app, "split-before")
        let meters = app.buttons.matching(identifier: "stallMeter")
        func resized() -> Int {
            let all = app.buttons["perfMeter"].firstMatch.value as? String ?? ""
            return Int(all.components(separatedBy: "page resized ×").dropFirst().first?.prefix { $0.isNumber } ?? "") ?? 0
        }
        func move(_ dx: CGFloat, _ why: String) {
            meters.firstMatch.tap()
            let x = bar.frame.midX
            let from = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: 200, thenHoldForDuration: 0.2)
            sleep(2)
            Self.meters(app, why)
            print("BUSY SPLIT \(why): bar \(x) then \(bar.frame.midX), resized \(resized())")
            XCTAssertEqual(bar.frame.midX, x + dx, accuracy: 12, "the bar is where the finger left it")
            XCTAssertLessThanOrEqual(resized(), 6, "the pages are not laid out again at every move")
            XCTAssertEqual(app.otherElements.matching(identifier: "pageCanvas").count, 2)
        }
        move(-90, "left")
        Self.shot(app, "split-left")
        move(130, "right")
        Self.shot(app, "split-right")
        // the right page's name is a menu with the pages of its section
        let name = app.buttons["sidePageName"].firstMatch
        XCTAssertTrue(name.label.contains("Test PDF"), name.label)
        name.tap()
        let other = app.buttons["Test page"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5), "the section's pages are listed")
        XCTAssertTrue(app.buttons["Another section…"].exists)
        Self.shot(app, "split-pages")
        other.tap() // it is on the left: they change places
        expectation(for: NSPredicate(format: "label CONTAINS 'Test page'"), evaluatedWith: name)
        waitForExpectations(timeout: 10)
        name.tap()
        app.buttons["Another section…"].tap()
        let busy = app.buttons["Busy page"].firstMatch
        XCTAssertTrue(busy.waitForExistence(timeout: 5))
        busy.tap()
        expectation(for: NSPredicate(format: "label CONTAINS 'Busy page'"), evaluatedWith: name)
        waitForExpectations(timeout: 15)
        sleep(2)
        Self.shot(app, "split-other-section")
        app.buttons["Close split view"].tap()
        expectation(for: NSPredicate(format: "count == 1"), evaluatedWith: app.otherElements.matching(identifier: "pageCanvas"))
        waitForExpectations(timeout: 10)
        Self.shot(app, "split-closed")
    }

    /// A picture among the words of a box: shown, selected, taken out of the text and brought back.
    func testPictureInText() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch(["-uitest-pictures"])
        let section = app.staticTexts["Picture week"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 20))
        if !app.staticTexts["Pictures"].firstMatch.waitForExistence(timeout: 5) { section.tap() }
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A long title'")).firstMatch.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        sleep(2)
        Self.shot(app, "picture-dark")
        app.staticTexts["Pictures"].firstMatch.tap()
        sleep(2)
        Self.shot(app, "picture-white")
        app.buttons["Draw"].tap()
        app.buttons["Type"].tap()
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        // the words above it, then the picture: it stands at the right of its box
        at(400, 165).tap()
        let box = app.textViews["textBox"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        let f = box.frame
        Self.shot(app, "picture-editing")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.maxX - 60, dy: f.minY + f.height / 2)).tap()
        let out = app.buttons["Out of the text"]
        sleep(1)
        Self.shot(app, "picture-tapped")
        print("t = box \(f) then \(box.exists ? "\(box.frame)" : "none")")
        XCTAssertTrue(out.waitForExistence(timeout: 5), "a tap selects the picture")
        Self.shot(app, "picture-selected")
        app.buttons["Middle"].tap()
        sleep(1)
        Self.shot(app, "picture-middle")
        out.tap()
        let into = app.buttons["Into the text"]
        XCTAssertTrue(into.waitForExistence(timeout: 5), "it is a picture of the page now")
        Self.shot(app, "picture-out")
        app.buttons["Undo"].firstMatch.tap()
        sleep(1)
        XCTAssertFalse(into.exists, "Undo puts it back in its line")
        Self.shot(app, "picture-undone")
    }

    func testTables() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = Self.launch()
        let section = app.staticTexts["Text week"].firstMatch
        XCTAssertTrue(section.waitForExistence(timeout: 20))
        // sections open and close with a tap: only tap it when its pages are not showing
        if !app.staticTexts["White table page"].firstMatch.waitForExistence(timeout: 5) { section.tap() }
        let titles = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'wrong: '"))
        // (what went wrong there is reported at the end, after the pictures)
        var page = app.staticTexts["Text checks passed"].firstMatch
        var wrong: String?
        if !page.waitForExistence(timeout: 8) {
            page = titles.firstMatch
            wrong = page.exists ? page.label : "no result"
            print("t = \(wrong ?? "")")
        }
        app.staticTexts["White table page"].firstMatch.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        sleep(2)
        Self.shot(app, "table-white")
        app.staticTexts["Table PDF"].firstMatch.tap()
        sleep(4)
        Self.shot(app, "table-pdf")
        page.tap()
        sleep(2)
        Self.shot(app, "table-dark")

        app.buttons["Draw"].tap()
        app.buttons["Type"].tap()
        XCTAssertFalse(app.buttons["Table"].exists, "no Table tab outside a table")
        // the box is 560 wide and starts at 64, 130 on the page: its table is in the lower half of it
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { canvas.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        at(120, 180).tap()
        let box = app.textViews["textBox"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        Self.keyboardReady(app)
        Self.shot(app, "table-editing")
        let frame = box.frame
        // a cell right under the text
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.minX + frame.width * 0.12, dy: frame.maxY + 28)).tap()
        let tab = app.buttons["Table"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "the Table tab is there with the cursor in a table")
        tab.tap()
        let below = app.buttons["Row below"]
        XCTAssertTrue(below.waitForExistence(timeout: 5))
        below.tap()
        box.typeText("new")
        app.buttons["Select"].tap()
        app.buttons["Row"].firstMatch.tap()
        sleep(1)
        Self.shot(app, "table-row-chosen")
        app.buttons["Merge"].tap()
        sleep(1)
        Self.shot(app, "table-merged")
        app.buttons["Undo"].firstMatch.tap()
        app.buttons["Shading"].tap()
        app.buttons["Shade 3 strong"].tap()
        sleep(1)
        Self.shot(app, "table-shaded")

        // a new table on an empty place: the ribbon goes to its tab, Tab walks through it
        at(700, 60).tap()
        XCTAssertFalse(app.buttons["Row below"].waitForExistence(timeout: 3), "the Table tab goes away again")
        app.buttons["Insert"].tap()
        app.buttons["Table"].firstMatch.tap()
        let grid = app.buttons["3 by 2"]
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(below.waitForExistence(timeout: 5), "a new table opens the Table tab")
        box.typeText("a\tb\tc\td\te\tf\tg")
        sleep(1)
        Self.shot(app, "table-new")
        XCTAssertEqual(box.value as? String, "g", "Tab after the last cell makes a row")
        XCTAssertNil(wrong, "text checks")
    }

    /// Hold a page, section, book or bag and drag it to another place.
    func testDragInLists() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-uitest-tree"]
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 90)
        sleep(4)
        // (a bag's row is one button, the others are words)
        func row(_ t: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", t)).firstMatch }
        // (the open bag's name is also the heading of the books beside it)
        func bag(_ t: String) -> XCUIElement { app.buttons[t].firstMatch }
        XCTAssertTrue(row("Chemistry").waitForExistence(timeout: 20))
        /// `part`: how far down the other row's words to let go; `beyond`: that many points further
        func drag(_ a: XCUIElement, to b: XCUIElement, part: Double = 0.5, beyond: Double = 0) {
            a.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.9, thenDragTo: b.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: part)).withOffset(CGVector(dx: 0, dy: beyond)),
                       withVelocity: 250, thenHoldForDuration: 0.3)
            sleep(2)
        }
        Self.shot(app, "lists-before")
        // a page above another one
        XCTAssertLessThan(row("Test page").frame.minY, row("Test PDF").frame.minY)
        drag(row("Test PDF"), to: row("Test page"), part: 0, beyond: -4)
        Self.shot(app, "lists-page")
        XCTAssertLessThan(row("Test PDF").frame.minY, row("Test page").frame.minY, "the page moved up")
        // a page into another section
        drag(row("Test page"), to: row("Busy week"))
        XCTAssertGreaterThan(row("Test page").frame.minY, row("Busy week").frame.minY, "the page is in the other section")
        // a book into a group
        // (the simulator gives the whole row as the frame of its words, so how far it stands in can't be measured)
        XCTAssertTrue(app.staticTexts["Empty group. Drag a book onto it."].exists)
        drag(row("Chemistry"), to: row("Exams"))
        Self.shot(app, "lists-group")
        XCTAssertFalse(app.staticTexts["Empty group. Drag a book onto it."].exists, "the book is in the group")
        XCTAssertLessThan(row("Chemistry").frame.minY, row("Physics").frame.minY)
        // a bag above another one
        // (a bag's frame is its whole row: above it the list ends)
        drag(bag("Second bag"), to: bag("Test bag"), part: 0, beyond: 5)
        Self.shot(app, "lists-bag")
        XCTAssertLessThan(bag("Second bag").frame.minY, bag("Test bag").frame.minY, "the bag moved up")
        // the same with the iPad upright
        XCUIDevice.shared.orientation = .portrait
        sleep(4)
        drag(bag("Second bag"), to: bag("Test bag"), part: 1, beyond: 8)
        XCTAssertGreaterThan(bag("Second bag").frame.minY, bag("Test bag").frame.minY, "the bag moved down again")
        Self.shot(app, "lists-upright")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(4)
        // a book into another bag
        // (resting on a bag opens it, and a slow machine rests longer than asked: so look into both)
        drag(row("Physics"), to: bag("Second bag"))
        bag("Second bag").tap()
        XCTAssertTrue(row("Physics").waitForExistence(timeout: 10), "the book is in the other bag")
        XCTAssertFalse(row("Chemistry").exists, "only that book went there")
        bag("Test bag").tap()
        XCTAssertTrue(row("Chemistry").waitForExistence(timeout: 10), "the other book stayed")
        XCTAssertFalse(row("Physics").exists, "the book left this bag")
        // holding still brings the menu, as before
        row("Busy week").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5), "the menu is still there")
        Self.shot(app, "lists-menu")
    }

    /// An answer from ChatGPT pasted on the page, and the equation window.
    func testFormulas() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-uitest-chat"]
        app.launch()
        _ = app.wait(for: .runningForeground, timeout: 90)
        sleep(4)
        let page = app.staticTexts["Test page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let canvas = app.otherElements["pageCanvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 15))
        sleep(2)
        app.buttons["Draw"].tap()
        app.buttons["Type"].tap()
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.62)).press(forDuration: 1.6)
        let paste = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paste' AND (elementType == %d OR elementType == %d)",
                                                                        XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue)).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let box = app.textViews["textBox"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        sleep(3)
        Self.shot(app, "chat-pasted")

        app.buttons["Insert"].tap()
        app.buttons["Equation"].tap()
        let latex = app.textViews["latexField"]
        XCTAssertTrue(latex.waitForExistence(timeout: 5))
        sleep(3)
        latex.typeText("x=")
        app.buttons["\\frac{}{}"].firstMatch.tap()
        latex.typeText("a+b")
        Self.shot(app, "equation-window")
        XCTAssertEqual(latex.value as? String, "x=\\frac{a+b}{}")
        app.buttons["Done"].firstMatch.tap()
        sleep(2)
        // LaTeX typed by hand turns into the formula when it is closed
        box.typeText(" \\(y^2\\) # ")
        sleep(1)
        XCTAssertFalse((box.value as? String ?? "").contains("y^2"), "typed LaTeX becomes a formula")
        app.buttons["Home"].tap()
        Self.shot(app, "equation-in-text")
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
                // (the CI simulator is slow and its keyboard closing can add a moment; a real freeze is seconds)
                XCTAssertLessThan(ms, 2000, "the app must not freeze (\(why))")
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
        Self.meters(app, "PDF opened")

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
        let export = app.buttons["Share"].firstMatch
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        Self.resetMeters(app)
        let exportStart = Date()
        export.tap()
        // the export window itself (its freeze is the window opening, before any PDF is made)
        if app.navigationBars["Export"].waitForExistence(timeout: 10) {
            Self.meters(app, "export window open after \(Int(Date().timeIntervalSince(exportStart) * 1000)) ms")
        }
        let share = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'sharePDF' OR label BEGINSWITH 'Share or save the PDF'")).firstMatch
        let made = share.waitForExistence(timeout: 45)
        if !made {
            // say what the export sheet shows instead
            print("EXPORT SHEET: " + app.staticTexts.allElementsBoundByIndex.prefix(40).map(\.label).joined(separator: " | "))
        }
        XCTAssertTrue(made, "the export PDF is made")
        print("PDF TIMING: export of 40 pages took \(Int(Date().timeIntervalSince(exportStart) * 1000)) ms")
        Self.meters(app, "export done")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "All 40 pages of this PDF, with your notes.")).firstMatch.exists)
        app.buttons["Done"].tap()
        let perf = app.buttons["perfMeter"].firstMatch
        if perf.waitForExistence(timeout: 5) { print("PDF TIMING perf: \(perf.value as? String ?? "?")") }

        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "PDF page"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
