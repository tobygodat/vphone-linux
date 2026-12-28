import Foundation
import FoundationNetworking
import SwiftDataHost
import SwiftUI
import SwiftUIWebCore
import WebGraphics
import WebGraphicsCairo
import UIKit
import UIKitWebCore
import WebCombine
import CoreLocation

private struct Leaf {
    enum Source { case semantics, segment, paint }

    var kind: String
    var role: String?
    var title: String
    var value: String?
    var identifier: String?
    var disabled = false
    var frame = CGRect.zero
    var source = Source.semantics
    var tap: (() -> Void)?
    var enter: ((String) -> Bool)?

    var isControl: Bool { kind != "text" }
    var visible: String { kind == "field" && value?.isEmpty == false ? value! : title }

    var json: [String: Any] {
        var fields: [String: Any] = ["kind": kind, "title": title]
        if let role = source == .paint ? "drawn" : role { fields["role"] = role }
        if let value { fields["value"] = value }
        if let identifier { fields["identifier"] = identifier }
        if isControl { fields["disabled"] = disabled }
        fields["rect"] = [frame.minX, frame.minY, frame.width, frame.height].map {
            $0.isFinite ? (Double($0) * 100).rounded() / 100 : -1
        }
        return fields
    }
}

private struct Outcome {
    var failure: String?
    var lenient: String?
}

@_silgen_name("vphone_reports") private func reports() -> [String]
@_silgen_name("vphone_report") private func report(_ call: String, _ note: String)
@_silgen_name("_dispatch_get_main_queue_handle_4CF") private func mainQueue() -> Int32

private let hasAnswers = Bundle.main.url(forResource: "vphone-responses", withExtension: "json") != nil

func requestForReport(_ request: String) -> String {
    let method = request.prefix { $0 != " " }
    guard var url = URLComponents(string: String(request.dropFirst(method.count + 1))) else { return String(method) }
    func sensitive(_ name: String) -> Bool {
        let key = (name.removingPercentEncoding ?? name).lowercased().filter(\.isLetter)
        return ["key", "token", "secret", "password", "signature", "credential", "authorization", "auth", "sig", "appid"].contains {
            key.hasSuffix($0)
        }
    }
    var redact = false
    url.percentEncodedPath = url.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false).map { part in
        defer { redact = sensitive(String(part)) }
        return redact || part.count >= 20 ? "REDACTED" : String(part)
    }.joined(separator: "/")
    url.percentEncodedQueryItems = url.percentEncodedQueryItems?.map { item in
        guard let value = item.value, sensitive(item.name) || value.count >= 20 else { return item }
        return URLQueryItem(name: item.name, value: "REDACTED")
    }
    return "\(method) \(url.string ?? "REDACTED")"
}

private func answerNote(_ kind: Int32) -> String? {
    guard hasAnswers, let text = note(kind) else { return nil }
    defer { free(UnsafeMutablePointer(mutating: text)) }
    return String(cString: text)
}

/// How often each other thread has slept and woken, or nil while one can run. Two equal results in a row mean that none ran in between.
private func threads() -> [String: String]? {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task") else { return [:] }
    var found: [String: String] = [:]
    for name in names where name != String(getpid()) {
        guard let text = try? String(contentsOfFile: "/proc/self/task/\(name)/status", encoding: .utf8) else { continue }
        let lines = text.split(separator: "\n")
        guard lines.contains(where: { $0.hasPrefix("State:") && $0.contains("S (sleeping)") }) else { return nil }
        found[name] = lines.filter { $0.contains("ctxt_switches") }.joined()
    }
    return found
}

/// Runs the main queue until it is empty and every other thread sleeps. Returns whether the main queue had work.
@MainActor private func rest(until end: TimeInterval, elapsed: Int) -> Bool {
    if hasAnswers { return settle(Int32(elapsed)) > 1 }
    var worked = false
    repeat {
        let first = threads()
        var main = pollfd(fd: mainQueue(), events: Int16(POLLIN), revents: 0)
        let queued = poll(&main, 1, 0) > 0
        _ = RunLoop.main.run(mode: .default, before: .distantPast)
        if queued || poll(&main, 1, 0) > 0 {
            worked = true
        } else if let first, first == threads() {
            return worked
        } else {
            usleep(50)
        }
    } while ProcessInfo.processInfo.systemUptime < end
    return false
}

/// Width x height, then the safe area's top and bottom, to compare with a recorded device.
private let device: (size: CGSize, top: Double, bottom: Double) = {
    let parts = (ProcessInfo.processInfo.environment["VPHONE_WINDOW"] ?? "402x874,62,34")
        .split { "x,".contains($0) }.compactMap { Double($0) }
    return (CGSize(width: parts[0], height: parts[1]), parts[2], parts[3])
}()

@MainActor private final class Screen {
    let runtime: any HostedScene
    let size: CGSize
    var clock = 0.0
    var leaves: [Leaf] = []
    var failure: String?

    init(_ runtime: any HostedScene) {
        self.runtime = runtime
        size = device.size
        settle()
    }

    func settle(elapsed: Int = 0) {
        let end = ProcessInfo.processInfo.systemUptime + 2
        var still = false
        let animationFrames = 200
        for frame in 1...(hasAnswers ? 1000 : animationFrames) {
            let worked = rest(until: end, elapsed: elapsed)
            _vphoneCheckObservations()
            let animating = runtime.advanceFrame(elapsed: 0.05)
            runtime.layout(in: size)
            // Layout starts animations and the work of `.task` and `onAppear`, so look for more once it is done.
            // Only the next frame says that a UIKit view's animation runs.
            let moving = animating || runtime.isAnimating
            let sampling = hasAnswers && frame >= animationFrames - 1 && !worked
            let quiet = (!moving || sampling) && !runtime.needsFrame && !rest(until: end, elapsed: elapsed)
            if quiet && still {
                leaves = read()
                return
            }
            still = quiet
        }
        if hasAnswers { failure = "The app keeps loading or changing by itself, so its screen never settles." }
        leaves = read()
    }

    func press(_ frame: CGRect) {
        let point = CGPoint(x: frame.midX, y: frame.midY)
        clock += 1
        runtime.pointerDown(at: point, type: .touch, time: clock)
        runtime.pointerUp(at: point, time: clock + 0.05)
    }

    private func painted() -> [Leaf] {
        var transform = CGAffineTransform.identity
        var saved: [CGAffineTransform] = []
        var result: [Leaf] = []
        for command in runtime.render(scale: 2).commands {
            switch command {
            case .save: saved.append(transform)
            case .restore: transform = saved.popLast() ?? .identity
            case .concat(let next): transform = next.concatenating(transform)
            case .drawText(let text, _, let origin, _):
                let frame = CGRect(origin: origin.applying(transform), size: .zero)
                result.append(Leaf(kind: "text", title: text, frame: frame, source: .paint))
            default: break
            }
        }
        return result
    }

    private func read() -> [Leaf] {
        let semantics = runtime.semanticsTree()
        let painted = painted()
        let known = semantics.map { $0.label + "\n" + ($0.textInput?.text ?? "") + "\n" + ($0.value ?? "") }
        let segmented = semantics.filter { $0.role == .segmented && !isTabView($0) }.map(\.frame)
        var result = painted.filter { text in
            if text.title.hasSuffix("…"), semantics.contains(where: {
                $0.role == .textField && $0.frame.contains(text.frame.origin) && $0.label.hasPrefix(text.title.dropLast())
            }) { return false }
            return !known.contains { $0.contains(text.title) } && !segmented.contains { $0.contains(text.frame.origin) }
        }
        for node in semantics { result += read(node, among: semantics, painted: painted) }
        return result
    }

    private func read(_ node: SemanticsNode, among nodes: [SemanticsNode], painted: [Leaf]) -> [Leaf] {
        let id = node.identifier, runtime = runtime
        let activate = { runtime.activate(semanticsIdentifier: id) }
        var leaf = Leaf(
            kind: "text", role: node.role == .text ? nil : node.role.rawValue, title: node.label, value: node.value,
            identifier: node.accessibilityIdentifier, disabled: !node.isEnabled, frame: node.frame
        )
        switch node.role {
        case .button, .link:
            leaf.kind = "button"
            leaf.tap = activate
        case .popUpButton:
            // The engine opens these only where the pointer lands, at the trailing edge of a form row.
            leaf.kind = "button"
            leaf.tap = { [self] in press(CGRect(x: node.frame.maxX - 10, y: node.frame.midY, width: 0, height: 0)) }
        case .checkbox, .switch:
            leaf.kind = "toggle"
            leaf.value = node.isOn == true ? "on" : "off"
            leaf.tap = activate
        case .textField:
            leaf.kind = "field"
            leaf.value = node.textInput?.text ?? ""
            leaf.tap = { runtime.textField(id, focused: true) }
            leaf.enter = { text in
                runtime.textField(id, focused: true)
                runtime.textField(id, didChange: text)
                return true
            }
        case .slider:
            leaf.kind = "field"
            leaf.value = node.range.map { String(format: "%g", $0.value) }
            leaf.enter = { text in
                guard let range = node.range, let value = Double(text),
                      (range.minimum...range.maximum).contains(value) else { return false }
                runtime.setValue(semanticsIdentifier: id, value: value)
                return true
            }
        case .stepper:
            let name = node.label.isEmpty ? label(beside: node, among: nodes) : node.label
            return [("Decrement", false), ("Increment", true)].map { action, increment in
                var button = leaf
                button.kind = "button"
                button.title = name.isEmpty ? action : "\(name), \(action)"
                button.identifier = node.accessibilityIdentifier.map { "\($0)-\(action)" }
                button.tap = { runtime.adjust(semanticsIdentifier: id, increment: increment) }
                return button
            }
        case .segmented:
            let options = isTabView(node) ? tabs(of: node, painted) : painted.filter { node.frame.contains($0.frame.origin) }
            return [leaf] + options.map { option in
                let y = isTabView(node) ? option.frame.minY : node.frame.midY
                // A tab's title can be wider than its tab, so aim near the middle of the 10-point text.
                let x = option.frame.minX + (isTabView(node) ? CGFloat(option.title.count) * 2.6 : 1)
                let frame = CGRect(x: x, y: y, width: 0, height: 0)
                return Leaf(kind: "button", title: option.title, value: option.title == node.value ? "selected" : nil,
                            disabled: leaf.disabled, frame: frame, source: .segment, tap: { [self] in press(frame) })
            }
        default:
            leaf.tap = { [self] in press(node.frame) }
        }
        return [leaf]
    }

    /// The engine reports a tab view as a segmented control that covers the whole view.
    private func isTabView(_ node: SemanticsNode) -> Bool { node.frame.height > 120 }

    /// The titles in the tab bar: the lowest text drawn for each tab named in the node's label.
    private func tabs(of node: SemanticsNode, _ painted: [Leaf]) -> [Leaf] {
        node.label.components(separatedBy: ", ").compactMap { title in
            painted.filter { $0.title == title }.max { $0.frame.minY < $1.frame.minY }
        }
    }

    private func label(beside node: SemanticsNode, among nodes: [SemanticsNode]) -> String {
        nodes.filter { $0.role == .text && $0.frame.maxX <= node.frame.minX && abs($0.frame.midY - node.frame.midY) < 12 }
            .max { $0.frame.maxX < $1.frame.maxX }?.label ?? ""
    }

    func apply(_ step: [String]) -> Outcome {
        if let failure { return Outcome(failure: failure) }
        let op = step[0], target = step[1]
        if op == "expect" || op == "absent" {
            let matches = leaves.filter { $0.visible == target }
            guard matches.isEmpty == (op == "absent") else {
                return Outcome(failure: "\(op) \(target.debugDescription); visible: \(leaves.map(\.visible))")
            }
            let onlyPainted = !matches.isEmpty && matches.allSatisfy { $0.source == .paint }
            return Outcome(lenient: onlyPainted ? "The text is drawn, but not in the accessibility tree" : nil)
        }
        let named = leaves.filter { $0.title == target || $0.identifier == target }
        var found = named.filter { $0.isControl && (op != "enterEnabled" || !$0.disabled) }
        var lenient: String?
        if found.isEmpty && op == "tap" {
            found = named.filter { $0.tap != nil }
            lenient = "Pressed the middle of an element that is not a control"
        }
        guard found.count == 1, let control = found.first else {
            let kind = op == "enterEnabled" ? "enabled control" : "control"
            return Outcome(failure: "Expected one \(kind) named \(target.debugDescription), found \(found.count)")
        }
        if op == "value" {
            let matches = control.value == step[2]
            return Outcome(failure: matches ? nil : "Expected \(step[2].debugDescription), got \(control.value?.debugDescription ?? "no value")")
        }
        if control.disabled { return Outcome(failure: "\(target) is disabled") }
        if op == "tap", let tap = control.tap {
            tap()
        } else if op != "tap", let enter = control.enter {
            guard enter(step[2]) else { return Outcome(failure: "\(target) does not accept \(step[2].debugDescription)") }
        } else {
            return Outcome(failure: "\(target) does not support \(op)")
        }
        settle()
        if let failure { return Outcome(failure: failure) }
        return Outcome(lenient: lenient)
    }

    func wait(for text: String, milliseconds: Int) -> (outcome: Outcome, elapsed: Int) {
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        let end = CombineClock.shared.start(milliseconds: milliseconds)
        var last: Int?
        var advanced = 0
        defer { CombineClock.shared.stop(at: last) }
        if hasAnswers { settle() }
        while true {
            let outcome = apply(["expect", text])
            if outcome.failure == nil || failure != nil { return (outcome, elapsed()) }
            if (hasAnswers ? advanced : elapsed()) >= milliseconds, CombineClock.shared.wait(before: end) == nil {
                let visible = leaves.map(\.visible)
                let failure = "eventually \(text.debugDescription) timed out after \(milliseconds) ms; visible: \(visible)"
                return (Outcome(failure: failure), elapsed())
            }
            let due = CombineClock.shared.wait(before: end)
            let next = CombineClock.shared.next(before: end).map { ($0 - end + milliseconds * 1_000_000) / 1_000_000 } ?? milliseconds
            func turn(_ seconds: Double) {
                // An app once hung on a busy machine in a run loop with a time limit, so wait for the main queue instead.
                var main = pollfd(fd: mainQueue(), events: Int16(POLLIN), revents: 0)
                _ = poll(&main, 1, Int32((seconds * 1000).rounded(.up)))
                advanced = min(elapsed(), next)
                settle(elapsed: advanced)
            }
            if due == 0, hasAnswers, VphoneAdapter.settle(Int32(next)) == 3 {
                advanced = next
                settle(elapsed: next)
                continue
            }
            last = due == 0 ? CombineClock.shared.fire { turn(0) } : nil
            if due != 0 { turn(min(due ?? 0.01, 0.01)) }
        }
    }

    func draw(_ step: Int) throws {
        let path = String(format: "%03d.svg", step)
        guard let context = vphone_svg_begin(path, size.width, size.height) else { throw CocoaError(.fileWriteUnknown) }
        painter.paint(runtime.render(scale: 1), into: OpaquePointer(context))
        vphone_svg_end(context)
    }
}

@MainActor private func drive(_ runtime: any HostedScene) {
    do {
        let steps = try JSONDecoder().decode([[String]].self, from: FileHandle.standardInput.readDataToEndOfFile())
        _vphoneResign = { if let id = runtime.focusedTextFieldIdentifier { runtime.textField(id, focused: false) } }
        let screen = Screen(runtime)
        var frames: [[String: Any]] = [], lenient: [[String: Any]] = [], completed = 0, failure: String?
        func capture(_ step: Int, waited: Int? = nil) throws {
            var frame: [String: Any] = ["step": step, "tree": screen.leaves.map(\.json)]
            if let waited { frame["waited_ms"] = waited }
            frames.append(frame)
            try screen.draw(step)
        }
        try capture(0)
        for step in steps {
            let outcome: Outcome
            if step[0] == "eventually" {
                let result = screen.wait(for: step[1], milliseconds: Int(step[2]) ?? 0)
                outcome = result.outcome
                try capture(completed + 1, waited: result.elapsed)
            } else {
                outcome = screen.apply(step)
                if outcome.failure == nil, ["tap", "enter", "enterEnabled"].contains(step[0]) { try capture(completed + 1) }
            }
            failure = outcome.failure
            if failure != nil { break }
            completed += 1
            if let reason = outcome.lenient { lenient.append(["step": completed, "reason": reason]) }
        }
        var trace: [String: Any] = ["completed": completed, "drawn": true, "frames": frames]
        if !lenient.isEmpty { trace["lenient"] = lenient }
        if let failure {
            let note = screen.failure == nil ? answerNote(1) : nil
            trace["failure"] = failure + (note.map { ". Requests " + $0 } ?? "")
        }
        if let unanswered = answerNote(0) { trace["unanswered"] = unanswered }
        if !reports().isEmpty { trace["reached"] = reports() }
        if _vphoneBackgroundState { trace["warnings"] = ["The app changed @State on a background thread"] }
        let symbols = ["without_icon": OpenSymbol.withoutIcon, "missing_on_ios": OpenSymbol.missingOnIOS].filter { !$0.value.isEmpty }
        if !symbols.isEmpty { trace["symbols"] = symbols }
        let data = try JSONSerialization.data(withJSONObject: trace, options: [.sortedKeys, .withoutEscapingSlashes])
        try data.write(to: URL(fileURLWithPath: "trace.json"))
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(2)
    }
}

@MainActor private func cairoText() -> any TextEngine { CairoTextEngine() }

private struct Assets: Decodable {
    struct Picture: Decodable { let file: String, width: Double, height: Double, template: Bool }
    var colors: [String: String] = [:]
    var images: [String: Picture] = [:]
}

@MainActor private let painter: CairoPainter = {
    let painter = CairoPainter()
    vphone_add_font("/engine/lib/Inter.woff2")
    painter.assetBase = Bundle.main.resourceURL?.appendingPathComponent("vphone-assets")
    return painter
}()

private func component(_ hex: Substring) -> Double { Double(Int(hex, radix: 16) ?? 0) / 255 }

@MainActor private func assets() -> AssetCatalog {
    guard let url = Bundle.main.url(forResource: "vphone-assets", withExtension: "json"),
          let assets = try? JSONDecoder().decode(Assets.self, from: Data(contentsOf: url)) else { return .empty }
    var colors: [String: [ColorVariant]] = [:]
    for (name, value) in assets.colors where value.hasPrefix("#") {
        let hex = value.dropFirst()
        func part(_ index: Int) -> Double { component(hex.dropFirst(index * 2).prefix(2)) }
        colors[name] = [ColorVariant(red: part(0), green: part(1), blue: part(2), alpha: hex.count == 8 ? part(3) : 1)]
    }
    let images = assets.images.map { name, picture in
        (name, CatalogImage(name: name, isTemplate: picture.template, variants: [
            ImageVariant(file: picture.file, scale: 1, pixelWidth: Int(picture.width.rounded()), pixelHeight: Int(picture.height.rounded())),
        ]))
    }
    return AssetCatalog(images: Dictionary(uniqueKeysWithValues: images), colors: colors)
}

@MainActor private final class LocalImages: _ImageLoading {
    private weak var scene: (any HostedScene)?
    private var requests: [String: Task<Void, Never>] = [:]
    private var states: [String: _ImageLoadState] = [:]

    init(_ scene: any HostedScene) { self.scene = scene }

    func state(for url: String) -> _ImageLoadState {
        if let state = states[url] { return state }
        if requests[url] != nil { return .loading }
        guard let address = URL(string: url), let scheme = address.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return .failed }
        requests[url] = Task { [weak self] in
            let answer = try? await URLSession.shared.data(from: address)
            guard let self, !Task.isCancelled else { return }
            if let (data, response) = answer, let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode), let size = painter.loadPNG(data, for: url) {
                states[url] = .loaded(pixelSize: size)
            } else {
                states[url] = .failed
            }
            requests[url] = nil
            scene?.imageLoadDidFinish()
        }
        return .loading
    }

    func cancel(_ url: String) { requests.removeValue(forKey: url)?.cancel() }
}

@MainActor private func prepare(_ scene: any HostedScene) {
    scene.textEngine = cairoText()
    scene.assetCatalog = assets()
    if hasAnswers { scene.imageLoader = LocalImages(scene) }
}

@MainActor private func configureScreen() {
    UIKitScene.shared.configureScreen(size: device.size, scale: 2)
    UIKitScene.shared._vphoneSafeArea(top: device.top, bottom: device.bottom)
}

private final class AppFont: VphoneFont {
    struct Metrics: Decodable { let ascent, descent, gap: Double }
    struct Index: Decodable { let choices: [String: [String]], metrics: [String: Metrics] }
    let ascent, descent, gap: Double
    private let font: OpaquePointer

    init?(_ path: URL, _ metrics: Metrics) {
        guard let font = vphone_open_font(path.path) else { return nil }
        self.font = font
        (ascent, descent, gap) = (metrics.ascent, metrics.descent, metrics.gap)
    }

    deinit { vphone_close_font(font) }

    func contains(_ code: UInt32) -> Bool { vphone_has_glyph(font, code) != 0 }

    func shape(_ text: String, size: Double, tabular: Bool, context: OpaquePointer?, x: Double, y: Double, spacing: Double) -> Double {
        vphone_shape(font, text, size, tabular ? 1 : 0, context.map(UnsafeMutableRawPointer.init), x, y, spacing)
    }

    static func install() {
        let folder = Bundle.main.bundleURL.appendingPathComponent("vphone-assets")
        let data = try? Data(contentsOf: folder.appendingPathComponent("web-fonts.json"))
        let index = data.flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
        var fonts: [String: AppFont] = [:]
        for (file, metrics) in index?.metrics ?? [:] {
            fonts[file] = AppFont(folder.appendingPathComponent(file), metrics)
        }
        let lock = NSLock()
        var replacements: [String: AppFont] = [:]
        let substitutes = [
            "futura": ("Jost", "Jost.ttf", Metrics(ascent: 1.07, descent: 0.375, gap: 0)),
            "futura-condensedextrabold": ("Barlow Condensed ExtraBold", "BarlowCondensed-ExtraBold.ttf", Metrics(ascent: 1, descent: 0.2, gap: 0)),
        ]
        VphoneText.appFont = { name, weight, italic in
            guard !["system", "system-serif", "system-rounded", "system-monospaced"].contains(name) else { return nil }
            let key = name.lowercased()
            if let files = index?.choices[key], files.count == 18 {
                let cut = (min(900, max(100, weight)) + 50) / 100 - 1
                if let face = fonts[files[cut + (italic ? 9 : 0)]] { return face }
            }
            return lock.withLock {
                if let face = replacements[key] { return face }
                if let (family, file, metrics) = substitutes[key],
                   let face = AppFont(URL(fileURLWithPath: "/web/additions/fonts/\(file)"), metrics) {
                    report("Font.custom", "\(family) in place of \(name)")
                    replacements[key] = face
                    return face
                }
                let label = name.count <= 64 && name.allSatisfy { $0.isLetter || $0.isNumber || " -_.".contains($0) }
                report("Font.custom", "Inter in place of \(label ? name : "an unknown font")")
                return nil
            }
        }
    }
}

@_cdecl("vphone_install") func install() {
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    func store(_ name: String) -> URL {
        let key = Data(name.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "-")
        return directory.appendingPathComponent("swiftdata-\(key).store")
    }
    _SwiftDataHost.store = (load: { name in
        do { return try String(contentsOf: store(name), encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }, save: { name, contents in
        if let contents {
            try contents.write(to: store(name), atomically: true, encoding: .utf8)
        } else {
            do { try FileManager.default.removeItem(at: store(name)) }
            catch CocoaError.fileNoSuchFile {}
        }
    })
    if hasAnswers { start() }
    MainActor.assumeIsolated {
        AppFont.install()
        if let point = ProcessInfo.processInfo.environment["VPHONE_WEB_LOCATION"] {
            let coordinates = point.split(separator: ",")
            if coordinates.count == 2, let latitude = Double(coordinates[0]), let longitude = Double(coordinates[1]) {
                CLLocationManager._vphoneSetLocation(latitude: latitude, longitude: longitude)
            }
        }
        prepare(UIKitScene.shared)
        configureScreen()
        _vphonePrepare = { runtime in
            prepare(runtime)
            runtime.safeAreaInsets = EdgeInsets(top: device.top, leading: 0, bottom: device.bottom, trailing: 0)
            runtime.hostPlatformProfile = .iOS
        }
        _vphoneHook = drive
        _vphoneSceneHost = { launched in
            if launched { drive(UIKitScene.shared) } else { configureScreen() }
        }
        _vphoneRegister = {
            if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: 0), "vphone_delegates") {
                unsafeBitCast(symbol, to: (@convention(c) () -> Void).self)()
            }
        }
    }
}
