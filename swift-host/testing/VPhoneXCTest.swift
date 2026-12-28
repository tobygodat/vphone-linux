import XCTest

/// Compiled into each test target. On Apple, both can wait without a limit. Here --timeout ends a test that hangs.
extension XCTestCase {
    /// XCTest on Linux has this property, but it does nothing. See `Stopping` in Runner.swift.
    nonisolated var continueAfterFailure: Bool {
        get { testGoesOn() }
        set { setTestGoesOn(newValue) }
    }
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
