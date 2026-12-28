import XCTest

final class TapTests: XCTestCase {
    func testAdd() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Cups: 1"].waitForExistence(timeout: 2))
    }
}
