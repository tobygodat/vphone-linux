import Foundation
import XCTest

/// VPhoneXCTest.swift gives each test target an XCTestCase of its own, which hides this one.
public typealias XCTestCaseOnLinux = XCTestCase

@_silgen_name("vphone_test_event") private func send(_ event: UnsafePointer<CChar>)

private func tell(_ event: [String: Any]) {
    send(String(decoding: try! JSONSerialization.data(withJSONObject: event), as: UTF8.self))
}

/// Something a test keeps for its report. app_tests.py writes it to a file.
public final class XCTAttachment: @unchecked Sendable {
    public enum Lifetime: Int, Sendable { case keepAlways, deleteOnSuccess }
    public enum ImageQuality: Int, Sendable { case original, medium, low }
    public var name: String?
    public var lifetime = Lifetime.deleteOnSuccess
    public var userInfo: [AnyHashable: Any]?
    public let uniformTypeIdentifier: String
    let data: Data, ending: String

    private init(_ data: Data, _ kind: String, _ ending: String) { (self.data, uniformTypeIdentifier, self.ending) = (data, kind, ending) }
    public convenience init(data: Data) { self.init(data, "public.data", "dat") }
    public convenience init(data: Data, uniformTypeIdentifier kind: String) {
        let known = ["public.png": "png", "public.jpeg": "jpg", "public.json": "json", "public.plain-text": "txt", "public.xml": "xml", "com.adobe.pdf": "pdf"]
        self.init(data, kind, known[kind] ?? "dat")
    }
    public convenience init(string: String) { self.init(Data(string.utf8), "public.plain-text", "txt") }
    public convenience init(screenshot: XCUIScreenshot) { self.init(screenshot.drawing ?? Data(), "public.svg-image", "svg") }
    public convenience init(screenshot: XCUIScreenshot, quality: ImageQuality) { self.init(screenshot: screenshot) }
    public convenience init(contentsOfFile file: URL) {
        self.init((try? Data(contentsOf: file)) ?? Data(), "public.data", file.pathExtension.isEmpty ? "dat" : file.pathExtension)
        name = file.lastPathComponent
    }

    fileprivate func keep() {
        tell(["event": "attachment", "name": name ?? "", "ending": ending, "keep": lifetime == .keepAlways, "data": data.base64EncodedString()])
    }
}

public protocol XCTActivity {
    var name: String { get }
    func add(_ attachment: XCTAttachment)
}
extension XCTestCase {
    public func add(_ attachment: XCTAttachment) { attachment.keep() }
}

public class XCTContext {
    private struct Activity: XCTActivity {
        let name: String
        func add(_ attachment: XCTAttachment) { attachment.keep() }
    }
    @discardableResult public class func runActivity<Result>(named name: String, block: (any XCTActivity) throws -> Result) rethrows -> Result {
        try block(Activity(name: name))
    }
}

// MARK: Measuring

public protocol XCTMetric { }
/// What the host can measure: a time. Others fail their test.
protocol TimeMetric: XCTMetric { func seconds(_ block: () -> Void) -> Double? }

public final class XCTClockMetric: TimeMetric {
    public init() {}
    func seconds(_ block: () -> Void) -> Double? {
        let start = ProcessInfo.processInfo.systemUptime
        block()
        return ProcessInfo.processInfo.systemUptime - start
    }
}
public final class XCTApplicationLaunchMetric: TimeMetric {
    public init(waitUntilResponsive: Bool = false) {}
    func seconds(_ block: () -> Void) -> Double? {
        Launches.all = []
        block()
        if Launches.all.isEmpty { XCTFail("The block to measure did not launch the app") }
        return Launches.all.last
    }
}
public final class XCTOSSignpostMetric: TimeMetric {
    private let isLaunch: Bool
    private init(launch: Bool) { isLaunch = launch }
    public convenience init(subsystem: String, category: String, name: String) { self.init(launch: false) }
    public static var applicationLaunch: any XCTMetric { XCTOSSignpostMetric(launch: true) }
    func seconds(_ block: () -> Void) -> Double? {
        if isLaunch { return XCTApplicationLaunchMetric().seconds(block) }
        unsupported("XCTOSSignpostMetric(subsystem:category:name:)")
        return nil
    }
}
public final class XCTCPUMetric: XCTMetric { public init() {} }
public final class XCTMemoryMetric: XCTMetric { public init() {} }
public final class XCTStorageMetric: XCTMetric { public init() {} }

public final class XCTMeasureOptions {
    public struct InvocationOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let manuallyStart = Self(rawValue: 1), manuallyStop = Self(rawValue: 2)
    }
    public init() {}
    public class var `default`: XCTMeasureOptions { XCTMeasureOptions() }
    public var iterationCount = 5
    public var invocationOptions: InvocationOptions = []
}

extension XCTestCase {
    /// As on Apple, the first run is not counted. There are no baselines, so a slow result never fails.
    public func measure(metrics: [any XCTMetric], options: XCTMeasureOptions = .default, block: () -> Void) {
        if !options.invocationOptions.isEmpty { return unsupported("XCTMeasureOptions.invocationOptions") }
        for metric in metrics {
            guard let metric = metric as? any TimeMetric else {
                unsupported("\(type(of: metric))")
                continue
            }
            var times: [Double] = []
            for run in 0...max(1, options.iterationCount) {
                guard let seconds = metric.seconds(block) else { return }
                if run > 0 { times.append(seconds) }
            }
            tell(["event": "measured", "metric": "\(type(of: metric))", "seconds": times])
        }
    }
    public func measure(options: XCTMeasureOptions, block: () -> Void) { measure(metrics: [XCTClockMetric()], options: options, block: block) }
}
