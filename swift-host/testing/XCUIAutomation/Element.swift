import Foundation
@_exported import struct SwiftUI.CGVector
import XCTest

public class XCUIElement: XCUIElementTypeQueryProvider, CustomStringConvertible, CustomDebugStringConvertible, @unchecked Sendable {
    let type: ElementType, named: String, search: Search
    private let within: XCUIApplication?
    var app: XCUIApplication { within ?? self as! XCUIApplication }

    init(_ app: XCUIApplication?, _ type: ElementType, _ named: String, _ search: @escaping Search) {
        (within, self.type, self.named, self.search) = (app, type, named, search)
    }

    // MARK: Finding

    public func descendants(matching type: ElementType) -> XCUIElementQuery { query.descendants(matching: type) }
    public func children(matching type: ElementType) -> XCUIElementQuery { query.children(matching: type) }
    public var firstMatch: XCUIElement { query.firstMatch }
    private var query: XCUIElementQuery { XCUIElementQuery(app, type, named, search) }

    public var exists: Bool { app.look().map { !search($0).isEmpty } ?? false }
    public func waitForExistence(timeout: TimeInterval) -> Bool { app.wait(timeout) { !self.search($0).isEmpty } }
    public func waitForNonExistence(timeout: TimeInterval) -> Bool { app.wait(timeout) { self.search($0).isEmpty } }
    public func wait<Value: Equatable>(for keyPath: KeyPath<XCUIElement, Value>, toEqual value: Value, timeout: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + timeout
        while true {
            if exists, self[keyPath: keyPath] == value { return true }
            if ProcessInfo.processInfo.systemUptime >= end { return false }
        }
    }

    /// The one element that this stands for. XCTest looks three times, a second apart, before the test fails.
    func resolve(_ action: String, file: StaticString, line: UInt) -> (Screen, Int)? {
        var last: Screen?
        guard app.isRunning(file: file, line: line) else { return nil }
        _ = app.wait(2) { last = $0; return !self.search($0).isEmpty }
        guard let last else { return nil }
        let found = search(last)
        if found.count == 1 { return (last, found[0]) }
        let texts = last.all.filter { $0.type != .application && !$0.label.isEmpty }.prefix(40).map(\.label)
        XCTFail("Failed to \(action) \(named): " + (found.isEmpty ? "No matches found. The screen shows \(texts)"
            : "Multiple matching elements found:\n" + found.map { last.line($0, 1) }.joined(separator: "\n")), file: file, line: line)
        return nil
    }

    // MARK: Reading

    private func read<Value>(_ usual: Value, _ value: (Found) -> Value) -> Value {
        resolve("get a snapshot of", file: "", line: 0).map { value($0.0.all[$0.1]) } ?? usual
    }
    public var elementType: ElementType { type == .any ? read(.any, \.type) : type }
    public var identifier: String { read("", \.identifier) }
    public var label: String { read("", \.label) }
    public var title: String { read("", \.title) }
    public var value: Any? { read(nil, \.value) }
    public var placeholderValue: String? { read(nil, \.placeholder) }
    public var isEnabled: Bool { read(false, \.isEnabled) }
    public var isSelected: Bool { read(false, \.isSelected) }
    /// Only a hardware keyboard or a remote moves this focus. iOS 27.2 says false for a field that is typed in, and true for its `hasKeyboardFocus`.
    public var hasFocus: Bool { read(false) { _ in false } }
    public var frame: CGRect { read(.zero, \.frame) }
    public var isHittable: Bool {
        guard let screen = app.look() else { return false }
        let found = search(screen)
        return found.count == 1 && screen.all[found[0]].isHittable
    }
    /// Apple reads any property by name. These are the ones that the screen has.
    public func value(forKey key: String) -> Any? {
        let known = Found(type: .any, identifier: "", label: "", title: "", isEnabled: true, isSelected: false, hasKeyboard: false, isHittable: false, frame: .zero).attributes
        guard known[key] != nil || ["value", "placeholderValue"].contains(key) else {
            unsupported("XCUIElement.value(forKey: \"\(key)\")")
            return nil
        }
        return read(nil) { $0.attributes[key] }
    }
    /// What a predicate sees of it, without a failure if it isn't there.
    public var attributes: [String: Any] {
        guard let screen = app.look(), let place = search(screen).first else { return ["exists": false, "isHittable": false, "hittable": false] }
        return screen.all[place].attributes
    }

    public func snapshot() throws -> any XCUIElementSnapshot {
        guard let (screen, place) = resolve("get a snapshot of", file: "", line: 0) else { throw CocoaError(.fileReadUnknown) }
        return Snapshot(screen: screen, place: place)
    }
    public var description: String { named }
    public var debugDescription: String {
        guard let screen = app.look(), let place = search(screen).first else { return "\(named): No matches found" }
        return screen.outline(of: place)
    }

    // MARK: Acting

    func act(_ words: String, _ request: [String: Any], file: StaticString, line: UInt) {
        guard let (screen, place) = resolve(words, file: file, line: line) else { return }
        Session.shared.ask(request.merging(["element": place, "screen": screen.number]) { $1 }, "Failed to \(words) \(named)", file: file, line: line)
    }

    public func tap(file: StaticString = #filePath, line: UInt = #line) { act("tap", ["op": "tap"], file: file, line: line) }
    public func doubleTap(file: StaticString = #filePath, line: UInt = #line) { act("double tap", ["op": "doubleTap"], file: file, line: line) }
    public func press(forDuration duration: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        act("press", ["op": "press", "seconds": duration], file: file, line: line)
    }
    public func swipeUp(velocity: XCUIGestureVelocity = .default, file: StaticString = #filePath, line: UInt = #line) { swipe("up", velocity, file, line) }
    public func swipeDown(velocity: XCUIGestureVelocity = .default, file: StaticString = #filePath, line: UInt = #line) { swipe("down", velocity, file, line) }
    public func swipeLeft(velocity: XCUIGestureVelocity = .default, file: StaticString = #filePath, line: UInt = #line) { swipe("left", velocity, file, line) }
    public func swipeRight(velocity: XCUIGestureVelocity = .default, file: StaticString = #filePath, line: UInt = #line) { swipe("right", velocity, file, line) }
    private func swipe(_ way: String, _ velocity: XCUIGestureVelocity, _ file: StaticString, _ line: UInt) {
        act("swipe \(way)", ["op": "swipe", "way": way, "velocity": Double(velocity.rawValue)], file: file, line: line)
    }

    public func typeText(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        act("type \(text.debugDescription) into", ["op": "type", "text": text], file: file, line: line)
    }
    public func adjust(toNormalizedSliderPosition position: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        act("adjust", ["op": "slide", "position": Double(position)], file: file, line: line)
    }
    public var normalizedSliderPosition: CGFloat {
        guard let text = value as? String, let percent = Double(text.replacingOccurrences(of: "%", with: "")) else { return 0 }
        return percent / 100
    }
    public func adjust(toPickerWheelValue value: String, file: StaticString = #filePath, line: UInt = #line) {
        act("adjust", ["op": "wheel", "text": value], file: file, line: line)
    }
    public func coordinate(withNormalizedOffset offset: CGVector) -> XCUICoordinate { XCUICoordinate(self, offset, .zero) }
    public func screenshot() -> XCUIScreenshot { app.picture() }

    // Not here yet. Each fails its test.
    public func twoFingerTap(file: StaticString = #filePath, line: UInt = #line) { unsupported("twoFingerTap()", file, line) }
    public func tap(withNumberOfTaps taps: Int, numberOfTouches touches: Int, file: StaticString = #filePath, line: UInt = #line) {
        if touches == 1, taps == 1 { return tap(file: file, line: line) }
        if touches == 1, taps == 2 { return doubleTap(file: file, line: line) }
        unsupported("tap(withNumberOfTaps: \(taps), numberOfTouches: \(touches))", file, line)
    }
    public func press(forDuration duration: TimeInterval, thenDragTo other: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("press(forDuration:thenDragTo:)", file, line)
    }
    public func pinch(withScale scale: CGFloat, velocity: CGFloat, file: StaticString = #filePath, line: UInt = #line) { unsupported("pinch(withScale:velocity:)", file, line) }
    public func rotate(_ rotation: CGFloat, withVelocity velocity: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("rotate(_:withVelocity:)", file, line)
    }
    public func typeKey(_ key: XCUIKeyboardKey, modifierFlags: KeyModifierFlags, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("typeKey(_:modifierFlags:)", file, line)
    }
    public func typeKey(_ key: String, modifierFlags: KeyModifierFlags, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("typeKey(_:modifierFlags:)", file, line)
    }

    public struct KeyModifierFlags: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = Self(rawValue: 1), shift = Self(rawValue: 2), control = Self(rawValue: 4), option = Self(rawValue: 8), command = Self(rawValue: 16)
        public static let alternate = option
    }
}

public struct XCUIGestureVelocity: RawRepresentable, Hashable, Sendable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
    public let rawValue: CGFloat
    public init(rawValue: CGFloat) { self.rawValue = rawValue }
    public init(_ rawValue: CGFloat) { self.rawValue = rawValue }
    public init(floatLiteral value: Double) { rawValue = value }
    public init(integerLiteral value: Int) { rawValue = CGFloat(value) }
    public static let `default` = Self(0), slow = Self(500), fast = Self(2000)
}

public struct XCUIKeyboardKey: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let delete = Self(rawValue: "\u{8}"), `return` = Self(rawValue: "\r"), enter = Self(rawValue: "\u{3}"), tab = Self(rawValue: "\t")
    public static let space = Self(rawValue: " "), escape = Self(rawValue: "\u{1B}"), forwardDelete = Self(rawValue: "\u{F728}")
    public static let upArrow = Self(rawValue: "\u{F700}"), downArrow = Self(rawValue: "\u{F701}"), leftArrow = Self(rawValue: "\u{F702}"), rightArrow = Self(rawValue: "\u{F703}")
}

/// A point that is found again each time it is used.
public class XCUICoordinate: @unchecked Sendable {
    public let referencedElement: XCUIElement
    private let part: CGVector, points: CGVector

    init(_ element: XCUIElement, _ part: CGVector, _ points: CGVector) { (referencedElement, self.part, self.points) = (element, part, points) }

    public func withOffset(_ offset: CGVector) -> XCUICoordinate {
        XCUICoordinate(referencedElement, part, CGVector(dx: points.dx + offset.dx, dy: points.dy + offset.dy))
    }
    public var screenPoint: CGPoint {
        let frame = referencedElement.frame
        return CGPoint(x: frame.minX + frame.width * part.dx + points.dx, y: frame.minY + frame.height * part.dy + points.dy)
    }
    private func act(_ words: String, _ op: String, _ file: StaticString, _ line: UInt, _ more: [String: Any] = [:]) {
        let point = ["part": [part.dx, part.dy], "points": [points.dx, points.dy]].mapValues { $0.map { Double($0) } }
        referencedElement.act("\(words) at a point of", more.merging(["op": op].merging(point as [String: Any]) { $1 }) { $1 }, file: file, line: line)
    }
    public func tap(file: StaticString = #filePath, line: UInt = #line) { act("tap", "tap", file, line) }
    public func doubleTap(file: StaticString = #filePath, line: UInt = #line) { act("double tap", "doubleTap", file, line) }
    public func press(forDuration duration: TimeInterval, file: StaticString = #filePath, line: UInt = #line) { act("press", "press", file, line, ["seconds": duration]) }
    public func press(forDuration duration: TimeInterval, thenDragTo other: XCUICoordinate, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("XCUICoordinate.press(forDuration:thenDragTo:)", file, line)
    }
    public func press(forDuration duration: TimeInterval, thenDragTo other: XCUICoordinate, withVelocity velocity: XCUIGestureVelocity,
                      thenHoldForDuration hold: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        unsupported("XCUICoordinate.press(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)", file, line)
    }
}
