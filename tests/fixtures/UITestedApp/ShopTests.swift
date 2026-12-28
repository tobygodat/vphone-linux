import XCTest

@MainActor final class ShopTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
    }

    func testArgumentsAndEnvironment() {
        app.launchArguments = ["--empty"]
        app.launchEnvironment = ["SHOP": "Corner"]
        app.launch()
        XCTAssertEqual(app.staticTexts["shop"].label, "Corner")
        XCTAssertFalse(app.buttons["Assam"].exists)
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.buttons["Assam"].exists)
    }

    func testControls() {
        app.launch()
        app.tabBars.buttons["Order"].tap()
        let gift = app.switches["Gift"]
        XCTAssertEqual(gift.value as? String, "0")
        // This touches the middle of the row, which isn't the switch.
        gift.tap()
        XCTAssertEqual(gift.value as? String, "0")
        gift.switches.firstMatch.tap()
        XCTAssertEqual(gift.value as? String, "1")
        app.segmentedControls.buttons["Iced"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["Iced"].isSelected)
        app.sliders["Warmth"].adjust(toNormalizedSliderPosition: 1)
        XCTAssertEqual(app.staticTexts["summary"].label, "Iced, 100")
        XCTAssertTrue(app.buttons["Sugar"].exists)
        XCTAssertTrue(app.staticTexts["Sugar"].exists)
        XCTAssertEqual(app.progressIndicators.count, 2)
        XCTAssertEqual(app.progressIndicators.firstMatch.value as? String, "50%")
        XCTAssertTrue(app.staticTexts["Draft"].exists)
        app.buttons["Sugar"].tap()
        XCTAssertTrue(app.buttons["Two"].exists)
        XCTAssertTrue(app.staticTexts["summary"].exists)
        XCTAssertFalse(app.staticTexts["summary"].isHittable)
    }

    func testDelete() {
        app.launch()
        app.cells.containing(.button, identifier: "Ceylon").firstMatch.swipeLeft()
        app.buttons["Delete"].tap()
        // A touch below the alert cancels it first.
        app.buttons["Assam"].tap()
        XCTAssertTrue(app.navigationBars["Assam"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.cells.containing(.button, identifier: "Ceylon").firstMatch.swipeLeft()
        app.buttons["Delete"].tap()
        app.alerts["Delete Tea?"].buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Ceylon"].waitForNonExistence(timeout: 1))
        XCTAssertTrue(app.buttons["Assam"].exists)
    }

    func testLate() {
        app.launch()
        XCTAssertTrue(app.staticTexts["Late"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Never"].waitForExistence(timeout: 0.1))
    }

    func testNavigation() {
        app.launch()
        app.buttons["Darjeeling"].tap()
        XCTAssertTrue(app.navigationBars["Darjeeling"].exists)
        XCTAssertEqual(app.navigationBars.buttons.element(boundBy: 0).label, "Teas")
        XCTAssertEqual(app.staticTexts["kind"].label, "Black, Loose")
        XCTAssertTrue(app.otherElements["Four minutes"].exists)
        app.buttons["Dry"].tap()
        XCTAssertTrue(app.buttons["Brewing"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Teas"].exists)
    }

    func testPicture() {
        app.launch()
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "Teas"
        picture.lifetime = .keepAlways
        add(picture)
        measure(metrics: [XCTApplicationLaunchMetric()]) { app.launch() }
    }

    func testScrolling() {
        app.launch()
        XCTAssertFalse(app.staticTexts["Cup 39"].exists)
        for _ in 0..<10 where !app.staticTexts["Cup 39"].exists { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["Cup 39"].exists)
        XCTAssertFalse(app.buttons["Assam"].exists)
    }

    func testTyping() {
        app.launch()
        app.buttons["Add"].tap()
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        let name = app.textFields["Name"]
        XCTAssertEqual(name.value as? String, "Name")
        name.tap()
        // The covered screen is still there, but out of reach.
        XCTAssertTrue(app.navigationBars["Teas"].exists)
        XCTAssertFalse(app.buttons["Assam"].isHittable)
        XCTAssertEqual(name.value(forKey: "hasKeyboardFocus") as? Bool, true)
        XCTAssertFalse(name.hasFocus)
        name.typeText("Black")
        name.doubleTap()
        name.typeText("Lady with a long name that fills the row")
        name.doubleTap()
        name.typeText("word")
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).doubleTap()
        name.typeText("Earl")
        XCTAssertEqual(name.value as? String, "Earl with a long word that fills the row")
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Earl with a long word that fills the row"].waitForExistence(timeout: 2))
    }
}
