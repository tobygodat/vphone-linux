import Foundation
import XCTest

/// Fails the test, so that a call without a meaning here never passes silently.
func unsupported(_ name: String, _ file: StaticString = "", _ line: UInt = 0) {
    XCTFail("\(name) isn't supported in UI tests on Linux", file: file, line: line)
}

/// The way to app_tests.py, which keeps the app in a live session.
final class Session: @unchecked Sendable {
    static let shared = Session()
    private let send: Int32, receive: UnsafeMutablePointer<FILE>?

    private init() {
        let pipes = (ProcessInfo.processInfo.environment["VPHONE_UI"] ?? "").split(separator: ",").compactMap { Int32($0) }
        (send, receive) = pipes.count == 2 ? (pipes[0], fdopen(pipes[1], "r")) : (-1, nil)
    }

    /// Returns nil after a failure, which the test then has.
    @discardableResult func ask(_ request: [String: Any], _ words: String = "", file: StaticString = "", line: UInt = 0) -> [String: Any]? {
        guard let receive else {
            XCTFail("Only a UI test target can control the app. This test runs inside it", file: file, line: line)
            return nil
        }
        var data = try! JSONSerialization.data(withJSONObject: request)
        data.append(UInt8(ascii: "\n"))
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(send, bytes.baseAddress! + sent, bytes.count - sent)
                if count <= 0 { exit(2) }
                sent += count
            }
        }
        var text: UnsafeMutablePointer<CChar>?, room = 0
        defer { free(text) }
        let size = getline(&text, &room, receive)
        guard size > 0, let text, let reply = (try? JSONSerialization.jsonObject(with: Data(bytes: text, count: size))) as? [String: Any] else { exit(2) }
        if let error = reply["error"] as? String {
            XCTFail(words.isEmpty ? error : "\(words): \(error)", file: file, line: line)
            return nil
        }
        return reply
    }
}

public final class XCUIApplication: XCUIElement, @unchecked Sendable {
    public var launchArguments: [String] = []
    public var launchEnvironment: [String: String] = [:]
    private let other: String?

    public init() {
        other = nil
        super.init(nil, .application, "Application") { $0.all.isEmpty ? [] : [0] }
    }
    /// Only the app under test runs here.
    public init(bundleIdentifier: String) {
        other = bundleIdentifier == ProcessInfo.processInfo.environment["VPHONE_UI_APP"] ? nil : bundleIdentifier
        super.init(nil, .application, "Application \(bundleIdentifier)") { $0.all.isEmpty ? [] : [0] }
    }

    public enum State: UInt, Sendable { case unknown = 0, notRunning, runningBackgroundSuspended, runningBackground, runningForeground }

    private func isOurs(_ file: StaticString, _ line: UInt) -> Bool {
        if let other { unsupported("XCUIApplication(bundleIdentifier: \"\(other)\")", file, line) }
        return other == nil
    }

    public func launch(file: StaticString = #filePath, line: UInt = #line) {
        guard isOurs(file, line) else { return }
        let reply = Session.shared.ask(["op": "launch", "arguments": launchArguments, "environment": launchEnvironment], "Failed to launch the app", file: file, line: line)
        if let seconds = reply?["seconds"] as? Double { Launches.all.append(seconds) }
    }
    public func activate(file: StaticString = #filePath, line: UInt = #line) {
        if state == .notRunning { launch(file: file, line: line) }
    }
    public func terminate() {
        if isOurs("", 0) { Session.shared.ask(["op": "terminate"]) }
    }
    public var state: State {
        guard isOurs("", 0), let reply = Session.shared.ask(["op": "state"]) else { return .unknown }
        return reply["running"] as? Bool == true ? .runningForeground : .notRunning
    }
    public func wait(for state: State, timeout: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while self.state != state {
            if ProcessInfo.processInfo.systemUptime >= end { return false }
            usleep(50_000)
        }
        return true
    }
    public func open(_ url: URL, file: StaticString = #filePath, line: UInt = #line) { unsupported("XCUIApplication.open(_:)", file, line) }

    func isRunning(file: StaticString, line: UInt) -> Bool {
        guard isOurs(file, line), let reply = Session.shared.ask(["op": "state"], file: file, line: line) else { return false }
        if reply["running"] as? Bool == true { return true }
        XCTFail(reply["ended"] as? String ?? "The app is not running. Call launch() first", file: file, line: line)
        return false
    }

    /// The screen once the app is idle, or nil if it doesn't run.
    func look() -> Screen? {
        guard isOurs("", 0) else { return nil }
        return Session.shared.ask(["op": "look"]).flatMap { $0["tree"] == nil ? nil : Screen($0) }
    }

    /// Lets the app go on until the screen is as asked. Returns whether that was in time.
    func wait(_ timeout: TimeInterval, until isDone: (Screen) -> Bool) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            guard let screen = look() else { return false }
            if isDone(screen) { return true }
            let left = end - ProcessInfo.processInfo.systemUptime
            if left <= 0 { return false }
            guard Session.shared.ask(["op": "change", "screen": screen.number, "timeout": Int(left * 1000) + 1]) != nil else { return false }
        }
    }

    func picture() -> XCUIScreenshot {
        XCUIScreenshot((Session.shared.ask(["op": "screenshot"], "Failed to take a screenshot")?["svg"] as? String).map { Data($0.utf8) })
    }
}

/// How long each launch took, for `XCTApplicationLaunchMetric`.
enum Launches { nonisolated(unsafe) static var all: [Double] = [] }

public final class XCUIScreen: Sendable {
    public static let main = XCUIScreen()
    public static var screens: [XCUIScreen] { [main] }
    public func screenshot() -> XCUIScreenshot { XCUIApplication().picture() }
}

/// The host draws its screens as SVG. There is no picture in Apple's sense to give away.
public final class XCUIScreenshot: Sendable {
    let drawing: Data?
    init(_ drawing: Data?) { self.drawing = drawing }
    public var pngRepresentation: Data {
        unsupported("XCUIScreenshot.pngRepresentation")
        return Data()
    }
}

public final class XCUIDevice: Sendable {
    public static let shared = XCUIDevice()
    public enum Button: Int, Sendable { case home = 1, volumeUp, volumeDown, action, camera }
    public func press(_ button: Button) { unsupported("XCUIDevice.press(_:)") }
}

extension XCTestCase {
    /// No other app and no iOS alert comes in between here, so there is nothing to handle.
    @discardableResult public func addUIInterruptionMonitor(withDescription description: String, handler: @escaping (XCUIElement) -> Bool) -> NSObjectProtocol { NSObject() }
    public func removeUIInterruptionMonitor(_ monitor: NSObjectProtocol) {}
}
