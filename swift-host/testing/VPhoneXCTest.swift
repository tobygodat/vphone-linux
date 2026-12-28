import XCTest

/// Compiled into each test target. On Apple, both can wait without a limit. Here --timeout ends a test that hangs.
extension XCTestCase {
    nonisolated(nonsending) func fulfillment(of expectations: [XCTestExpectation], enforceOrder: Bool = false,
                                             file: StaticString = #file, line: Int = #line) async {
        await fulfillment(of: expectations, timeout: 1e8, enforceOrder: enforceOrder, file: file, line: line)
    }
    nonisolated func wait(for expectations: [XCTestExpectation], enforceOrder: Bool = false, file: StaticString = #file, line: Int = #line) {
        wait(for: expectations, timeout: 1e8, enforceOrder: enforceOrder, file: file, line: line)
    }
}
