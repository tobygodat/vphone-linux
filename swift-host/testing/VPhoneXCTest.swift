import XCTest

/// Compiled into each test target, whose tests inherit from this class instead of the one in XCTest on Linux.
nonisolated open class XCTestCase: XCTestCaseOnLinux {
    /// Apple's run where their caller does. In XCTest on Linux they leave it, and Swift 6 refuses super.setUp() on the main actor.
    nonisolated(nonsending) open override func setUp() async throws {}
    nonisolated(nonsending) open override func tearDown() async throws {}

    /// XCTest on Linux has this property, but it does nothing. See `Stopping` in Runner.swift.
    open override var continueAfterFailure: Bool {
        get { testGoesOn() }
        set { setTestGoesOn(newValue) }
    }

    /// On Apple, both can wait without a limit. Here --timeout ends a test that hangs.
    nonisolated(nonsending) func fulfillment(of expectations: [XCTestExpectation], enforceOrder: Bool = false,
                                             file: StaticString = #file, line: Int = #line) async {
        await fulfillment(of: expectations, timeout: 1e8, enforceOrder: enforceOrder, file: file, line: line)
    }
    nonisolated func wait(for expectations: [XCTestExpectation], enforceOrder: Bool = false, file: StaticString = #file, line: Int = #line) {
        wait(for: expectations, timeout: 1e8, enforceOrder: enforceOrder, file: file, line: line)
    }
}

@_silgen_name("vphone_test_goes_on") nonisolated private func testGoesOn() -> Bool
@_silgen_name("vphone_test_set_goes_on") nonisolated private func setTestGoesOn(_ value: Bool)
