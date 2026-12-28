import Combine
import XCTest
@testable import Tea_Shop

class ShopCase: XCTestCase {
    var cart: Cart!
    static var order: [String] = []
    override func setUp() { cart = Cart() }
    override func tearDown() { cart = nil }
    func testStartsEmpty() { XCTAssertEqual(cart.cups, 0) }
}

final class CartTests: ShopCase {
    override class func setUp() { order = ["class"] }
    override func setUpWithError() throws { Self.order.append("set up") }

    func testAppIsRunning() { XCTAssertTrue(Cart.shared.opened) }
    func testAdd() {
        XCTAssertEqual(Self.order, ["class", "set up"])
        cart.add()
        XCTAssertEqual(cart.cups, 1)
    }
    func testNoticeComesAfterAPause() {
        let saved = expectation(description: "saved")
        let watching = cart.$notice.dropFirst().sink { XCTAssertEqual($0, "Saved 2"); saved.fulfill() }
        cart.add()
        cart.add()
        wait(for: [saved], timeout: 2)
        watching.cancel()
    }
    func testPrices() throws {
        XCTAssertEqual(try cart.price(of: "Assam"), 4)
        XCTAssertThrowsError(try cart.price(of: "Mud")) { XCTAssertEqual($0 as? Cart.Unknown, Cart.Unknown(tea: "Mud")) }
    }
    func testFixture() throws {
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "order", withExtension: "txt"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "two Assam\n")
    }
    func testWaitsWithoutALimit() async {
        let saved = expectation(description: "saved")
        let watching = cart.$notice.dropFirst().sink { _ in saved.fulfill() }
        cart.add()
        await fulfillment(of: [saved])
        watching.cancel()
    }
    func testFetch() async { let count = await cart.fetch(); XCTAssertEqual(count, 3) }
    func testSkipped() throws { throw XCTSkip("needs a kettle") }
    func testIsDebugBuild() { XCTAssertTrue(Menu.isDebug) }
    func helper() { XCTFail("not a test") }
    func testNeedsAnArgument(_ count: Int) { XCTFail("not a test") }
}

@MainActor final class ScreenTests: XCTestCase {
    private var cart = Cart()
    override func setUp() async throws { cart = Cart() }
    override func setUpWithError() throws { cart.add() }
    override func tearDown() {
        cart = Cart()
        super.tearDown()
    }
    func testMain() { MainActor.assertIsolated(); XCTAssertEqual(cart.cups, 1) }
    func testMainLater() async throws {
        try await Task.sleep(nanoseconds: 1_000_000)
        MainActor.assertIsolated()
        XCTAssertEqual(cart.cups, 1)
    }
}
