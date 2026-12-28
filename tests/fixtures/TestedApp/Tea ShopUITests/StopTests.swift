import XCTest

/// A failure ends each of these tests, so nothing after it may run.
final class StopTests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDown() { print("tore down \(name)") }

    func testAsync() async {
        XCTAssertTrue(false, "first")
        XCTFail("second")
    }
    func testMissing() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Nowhere"].tap()
        XCTFail("second")
    }
    @MainActor func testOnMain() {
        XCTAssertTrue(false, "first")
        XCTFail("second")
    }
    func testThrowing() throws {
        XCTAssertTrue(false, "first")
        XCTFail("second")
    }
    func testWorks() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts["Cups: 1"].waitForExistence(timeout: 2))
    }
}
