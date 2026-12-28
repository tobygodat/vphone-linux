import Foundation
@_spi(Resources) import SwiftUI
import XCTest
#if VPHONE_COMBINE
import Combine
#endif
#if VPHONE_SWIFT_TESTING
import Testing
#endif

/// Starts the app and runs its tests in it once the first screen is there, as Xcode does. app_tests.py reads the events.
@main @MainActor enum Runner {
    static let environment = ProcessInfo.processInfo.environment

    static func main() {
        Launch.shown.append(launched)
        _ = startApp(CommandLine.argc, CommandLine.unsafeArgv)
    }

    static func launched() {
        guard Launch.shown.isEmpty else { return Launch.shown.append(launched) }  // What the app does on becoming active comes first.
        if let problem = Launch.problem {
            Events.send(["event": "problem", "message": problem])
            exit(1)
        }
        Events.send(["event": "launched"])
        #if VPHONE_COMBINE
        runClock()
        #endif
        let done = Set((environment["VPHONE_TESTS_DONE"].flatMap(FileManager.default.contents) ?? Data())
            .split(separator: UInt8(ascii: "\n")).map { String(decoding: $0, as: UTF8.self) })
        let entries = allTests().compactMap { name, entry -> XCTestCaseEntry? in
            let left = entry.allTests.filter { !done.contains("\(name)/\($0.0)") }
            return left.isEmpty ? nil : (entry.testCaseClass, left)
        }
        if !entries.isEmpty {
            XCTestObservationCenter.shared.addTestObserver(Observer())
            let _: CInt = XCTMain(entries, arguments: [CommandLine.arguments[0]])
        }
        #if VPHONE_SWIFT_TESTING
        runSwiftTesting(skipping: done)
        #endif
        Events.send(["event": "finished"])
        exit(0)
    }

    #if VPHONE_COMBINE
    /// Checks move Combine's clock themselves. A test waits for real time.
    static func runClock() {
        let clock = CombineClock.shared
        _ = clock.start(milliseconds: 1 << 40)
        RunLoop.main.add(Timer(timeInterval: 0.002, repeats: true) { _ in
            while clock.wait(before: .max) == 0 { _ = clock.fire {} }
        }, forMode: .common)
    }
    #endif

    #if VPHONE_SWIFT_TESTING
    static func runSwiftTesting(skipping done: Set<String>) {
        var arguments = __CommandLineArguments_v0()
        arguments.eventStreamOutputPath = "/dev/fd/\(Events.file)"
        arguments.eventStreamSchemaVersion = "0"
        arguments.parallel = environment["VPHONE_TESTS_SERIAL"] == nil
        arguments.skip = done.map { "^\(NSRegularExpression.escapedPattern(for: $0))$" }
        let running = Running()
        Task.detached { [arguments] in
            let _: CInt = await Testing.__swiftPMEntryPoint(passing: arguments)
            await MainActor.run { running.isOver = true }
        }
        while !running.isOver {
            if !RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) { usleep(1000) }
        }
    }

    final class Running { var isOver = false }
    #endif
}

@_silgen_name("vphone_app_main")
private func startApp(_ count: Int32, _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

enum Events {
    static let file = Int32(ProcessInfo.processInfo.environment["VPHONE_TESTS_EVENTS"]!)!

    static func send(_ event: [String: Any]) {
        var data = try! JSONSerialization.data(withJSONObject: event)
        data.append(UInt8(ascii: "\n"))
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(file, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { _exit(2) }
                sent += count
            }
        }
    }
}

private final class Observer: XCTestObservation {
    private func name(_ test: XCTestCase) -> String {
        "\(String(reflecting: type(of: test)))/\(test.name.split(separator: ".").last ?? "")"
    }

    func testCaseWillStart(_ test: XCTestCase) {
        Events.send(["event": "started", "test": name(test)])
    }
    func testCase(_ test: XCTestCase, didFailWithDescription description: String, inFile file: String?, atLine line: Int) {
        Events.send(["event": "failed", "test": name(test), "message": description, "file": file ?? "", "line": line])
    }
    func testCaseDidFinish(_ test: XCTestCase) {
        Events.send(["event": "ended", "test": name(test), "skipped": test.testRun?.hasBeenSkipped ?? false,
                     "seconds": test.testRun?.totalDuration ?? 0])
    }
}
