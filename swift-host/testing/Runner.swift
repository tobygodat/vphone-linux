import Foundation
@_spi(Resources) import SwiftUI
import XCTest
#if VPHONE_COMBINE
import Combine
#endif
#if VPHONE_SWIFT_TESTING
import Testing
#endif

/// Starts the app and runs its unit tests in it once the first screen is there, as Xcode does. UI tests run in a process of
/// their own, and the app in others, which only show it. app_tests.py reads the events.
@main @MainActor enum Runner {
    static let environment = ProcessInfo.processInfo.environment

    static func main() {
        if environment["VPHONE_UI"] != nil { return run() }
        if CommandLine.arguments.dropFirst().first != "--swift-host-live" { Launch.shown.append(launched) }
        _ = startApp(CommandLine.argc, CommandLine.unsafeArgv)
    }

    static func launched() {
        guard Launch.shown.isEmpty else { return Launch.shown.append(launched) }  // What the app does on becoming active comes first.
        if let problem = Launch.problem {
            Events.send(["event": "problem", "message": problem])
            exit(1)
        }
        #if VPHONE_COMBINE
        runClock()
        #endif
        run()
    }

    private static func run() {
        Events.send(["event": "launched"])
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
        let others = environment["VPHONE_TESTS_OTHERS"]?.split(separator: ",").map { "^\($0)\\." } ?? []
        arguments.skip = done.map { "^\(NSRegularExpression.escapedPattern(for: $0))$" } + others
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
        (Stopping.goesOn, Stopping.started) = (true, ProcessInfo.processInfo.systemUptime)
        Events.send(["event": "started", "test": name(test)])
    }
    func testCase(_ test: XCTestCase, didFailWithDescription description: String, inFile file: String?, atLine line: Int) {
        Events.send(["event": "failed", "test": name(test), "message": description, "file": file ?? "", "line": line])
        if !Stopping.goesOn { Stopping.stop(test, name(test)) }
    }
    func testCaseDidFinish(_ test: XCTestCase) {
        Events.send(["event": "ended", "test": name(test), "skipped": test.testRun?.hasBeenSkipped ?? false,
                     "seconds": test.testRun?.totalDuration ?? 0])
    }
}

/// XCTest on Linux can't leave a test in the middle. After `continueAfterFailure = false`, the process ends instead, and
/// app_tests.py runs the rest in a new one.
enum Stopping {
    nonisolated(unsafe) static var goesOn = true
    nonisolated(unsafe) static var started = 0.0
    nonisolated(unsafe) private static var isStopping = false

    static func stop(_ test: XCTestCase, _ name: String) {
        guard !isStopping else { return }  // A failure in tearDown.
        isStopping = true
        nonisolated(unsafe) let test = test
        func leave() -> Never {
            do { try test.tearDownWithError() } catch {
                Events.send(["event": "failed", "test": name, "message": "tearDownWithError threw \(error)", "file": "", "line": 0])
            }
            test.tearDown()
            Events.send(["event": "ended", "test": name, "skipped": false, "seconds": ProcessInfo.processInfo.systemUptime - started])
            Events.send(["event": "stopped"])
            fflush(nil)
            _exit(0)
        }
        if Thread.isMainThread { leave() }
        DispatchQueue.main.async { leave() }
        while true { sleep(1000) }
    }
}

/// What XCUIAutomation reports about the test that runs, as JSON.
@_cdecl("vphone_test_event") func sendTestEvent(_ event: UnsafePointer<CChar>) {
    Events.send(try! JSONSerialization.jsonObject(with: Data(String(cString: event).utf8)) as! [String: Any])
}
@_cdecl("vphone_test_goes_on") func testGoesOn() -> Bool { Stopping.goesOn }
@_cdecl("vphone_test_set_goes_on") func setTestGoesOn(_ value: Bool) { Stopping.goesOn = value }
