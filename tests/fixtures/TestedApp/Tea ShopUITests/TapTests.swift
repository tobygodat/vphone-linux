import XCTest

final class TapTests: XCTestCase {
    func testAdd() { XCUIApplication().launch() }

    func testScreen() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        print(app.debugDescription)
        XCTAssertGreaterThan(app.staticTexts.count, 0)
    }

    func testUnsupported() {
        XCUIDevice.shared.press(.home)
    }
}
