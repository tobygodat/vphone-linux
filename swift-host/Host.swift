#if VPHONE_EVENTUALLY
import Foundation
#else
import FoundationEssentials
#endif
import Glibc
#if VPHONE_COMBINE
import Combine
#endif

@_silgen_name("swift_host_start") private func startResponses()
@_silgen_name("swift_host_settle") private func settleResponses(_ elapsed: Int32) -> Int32
@_silgen_name("swift_host_note") private func responsesNote(_ kind: Int32) -> UnsafePointer<CChar>?

@preconcurrency @MainActor public protocol App {
    associatedtype Body: Scene
    init()
    var body: Body { get }
}

extension App {
    public static func main() throws {
        Host.start()
        Host.buildingRoot = true
        let app = Self()
        Host.buildingRoot = false
        try Host.run(Launch.root(AppRoot(app: app)))
    }
}

@preconcurrency @MainActor public protocol Scene {
    /// The views of the scene's window.
    var content: Group { get }
}

public struct WindowGroup: Scene {
    public let content: Group
    public init(@ViewBuilder content: () -> Group) { self.content = content() }
}

/// The app at the root of the tree, so that it can have state of its own.
private struct AppRoot<Content: App>: View {
    let app: Content
    var body: Group { app.body.content }
}

struct Frame {
    let step: Int
    let treeJSON: String
    let waitedMS: Int?

    init(step: Int, tree: [Node], waitedMS: Int? = nil) throws {
        self.step = step
        treeJSON = try Node.json(of: tree)
        self.waitedMS = waitedMS
    }
}

@MainActor struct Trace {
    var frames: [Frame] = []
    var completed = 0
    var failure: String?

    func encoded() throws -> String {
        var json = "{\"completed\":\(completed),\"frames\":["
        for (index, frame) in frames.enumerated() {
            if index != 0 { json += "," }
            json += "{\"step\":\(frame.step),\"tree\":"
            json += frame.treeJSON
            if let elapsed = frame.waitedMS { json += ",\"waited_ms\":\(elapsed)" }
            json += "}"
        }
        json += "]"
        if let failure {
            let note = responsesNote(1).map { ". Requests " + String(cString: $0) } ?? ""
            json += ",\"failure\":" + (try quoted(failure + note))
        }
        if let effects = try SideEffects.json() { json += ",\"effects\":" + effects }
        if let requests = responsesNote(0) { json += ",\"unanswered\":" + (try quoted(String(cString: requests))) }
        json += "}"
        return json
    }
}

extension Node {
    static func json(of nodes: [Node]) throws -> String {
        var json = ""
        if Appearance.isDark || nodes.contains(where: { $0.needsOrder }) { try json.appendOrdered(nodes, isRoot: true) }
        else { try json.appendNodes(nodes) }
        return json
    }

    /// What a screen shows, for telling whether it changed.
    static func text(of nodes: [Node]) -> String { (try? json(of: nodes)) ?? "" }
}

func quoted(_ text: String) throws -> String {
    if text.utf8.allSatisfy({ $0 >= 32 && $0 != 34 && $0 != 92 }) {
        return "\"\(text)\""
    }
    return String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
}

extension String {
    mutating func appendObject(_ key: String, _ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self += ",\"\(key)\":" + String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    mutating func appendNumber(_ key: String, _ value: Double) throws {
        self += ",\"\(key)\":"
        if let integer = Int(exactly: value) {
            self += String(integer)
        } else {
            self += String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
    }

    /// Which steps a view hears because of its gestures.
    mutating func appendTouches(_ node: Node) {
        var names: [String] = []
        for case .place(let mark) in node.steps { names += mark.touches.filter { !names.contains($0) } }
        if !names.isEmpty { self += ",\"touch\":\(names)" }
    }

    mutating func appendFont(_ node: Node) throws {
        if let font = node.font {
            self += ",\"font\":\"\(font.rawValue)\""
            if let (size, weight) = font.exact {
                try appendNumber("fontSize", size)
                self += ",\"fontWeight\":\(weight.rawValue)"
            }
            if font.design != .default { self += ",\"fontDesign\":\"\(font.design.rawValue)\"" }
            if font.isItalic { self += ",\"italic\":true" }
        }
    }

    fileprivate mutating func appendNodes(_ nodes: [Node]) throws {
        self += "["
        for (index, node) in nodes.enumerated() {
            if index != 0 { self += "," }
            let back = node.flatBackdrop
            self += "{\"kind\":\"\(back == nil ? node.kind : "overlay")\""
            if let title = node.title { self += ",\"title\":" + (try quoted(title)) }
            if let value = node.value { self += ",\"value\":" + (try quoted(value)) }
            if let id = node.identifier { self += ",\"identifier\":" + (try quoted(id)) }
            if let label = node.label { self += ",\"label\":" + (try quoted(label)) }
            if let children = node.children {
                self += ",\"children\":"
                try appendNodes(back == nil ? children : Array(children.dropFirst()))
            }
            if let gap = node.gap { try appendNumber("gap", gap) }
            if let padding = node.padding { try appendNumber("padding", padding) }
            if let radius = node.radius { try appendNumber("radius", radius) }
            if node.shadowRadius > 0 { try appendNumber("shadowRadius", node.shadowRadius) }
            if let disabled = node.disabled { self += ",\"disabled\":\(disabled)" }
            appendTouches(node)
            if let bold = node.bold { self += ",\"bold\":\(bold)" }
            if let symbol = node.symbol { try appendObject("symbol", symbol) }
            if let alignment = node.alignment { self += ",\"alignment\":\"\(alignment.rawValue)\"" }
            try appendFont(node)
            if let foreground = node.foreground { self += ",\"foreground\":\"\(foreground.rawValue)\"" }
            if let background = node.background ?? back?.foreground { self += ",\"background\":\"\(background.rawValue)\"" }
            if let gradient = node.gradient ?? back?.gradient { self += ",\"gradient\":" + gradient }
            if let fill = node.labelBackground { self += ",\"labelBackground\":\"\(fill.rawValue)\"" }
            if let border = node.border {
                self += ",\"border\":\"\(border.color.rawValue)\""
                try appendNumber("borderWidth", border.width)
            }
            if let style = node.style { self += ",\"style\":\"\(style.rawValue)\"" }
            if let tint = node.tint { self += ",\"tint\":\"\(tint.rawValue)\"" }
            if let title = node.navigationTitle { self += ",\"navigationTitle\":" + (try quoted(title)) }
            if let mode = node.navigationBar {
                self += mode == .inline ? ",\"navigationBar\":\"inline\"" : ",\"navigationBar\":\"large\""
            }
            if let keyboard = node.keyboardType { self += ",\"keyboardType\":\"\(keyboard.rawValue)\"" }
            if node.textFieldStyle != nil { self += ",\"textFieldStyle\":\"roundedBorder\"" }
            if let caps = node.autocapitalization { self += ",\"autocapitalization\":\"\(caps.rawValue)\"" }
            if let width = node.maxWidth {
                if width == .infinity { self += ",\"maxWidth\":\"infinity\"" }
                else { try appendNumber("maxWidth", width) }
            }
            if let height = node.maxHeight { try appendNumber("maxHeight", height) }
            if let width = node.frameWidth { try appendNumber("frameWidth", width) }
            if let height = node.frameHeight { try appendNumber("frameHeight", height) }
            if let padding = node.edgePadding {
                self += ",\"edgePadding\":"
                self += String(decoding: try JSONEncoder().encode(padding), as: UTF8.self)
            }
            self += "}"
        }
        self += "]"
    }
}

@_cdecl("swift_host_load_codecs")
func loadCodecs() {
    _ = try? JSONDecoder().decode([[String]].self, from: Data("[[\"\"]]".utf8))
}

extension Node {
    fileprivate var visibleText: String? { kind == "field" && value != "" ? value : title }

    func shows(_ text: String) -> Bool {
        visibleText == text || label == text || parts?.joined().contains { $0.leaves().contains { $0.shows(text) } } == true
    }

    func leaves(disabled parent: Bool = false) -> [Node] {
        if isHidden { return [] }
        let disabled = parent || self.disabled == true
        var behind: [Node] = [], front: [Node] = []
        /// The gestures on this view are also those of what it holds.
        func inside(_ nodes: [Node], _ first: Int) -> [Node] {
            let leaves = nodes.flatMap { $0.leaves(disabled: disabled) }
            guard steps[first...].contains(where: \.isPlace) else { return leaves }
            let marks = steps[first...].filter(\.isPlace)
            return leaves.map { leaf in
                var leaf = leaf
                leaf.steps += marks
                return leaf
            }
        }
        if ordered {
            for (index, step) in steps.enumerated().reversed() { if case .behind(let nodes, _) = step { behind += inside(nodes, index) } }
            for (index, step) in steps.enumerated() { if case .front(let nodes, _) = step { front += inside(nodes, index) } }
        }
        if let children { return behind + inside(children, 0) + front }
        var leaf = self
        leaf.disabled = disabled
        return behind + [leaf] + front
    }
}

@MainActor enum Host {
    static var buildingRoot = false
    static var buildingBody = false
    static var unsupported: String?
    static func start() {
        MainThread.note()
        startResponses()
    }

    static var showsSheet: Bool { last?.level.showing != nil }

    static func appearanceChanged() { if let last { Appearance.apply(to: last) } }

    static func endEditing() -> Bool {
        defer { last?.focus = nil }
        return last?.focus != nil
    }

    /// Keeps the views until the process ends, so that nothing is released after the last step.
    private static var last: ViewTree?

    /// Rebuilds the screen until the app is idle and has every answer that --responses owes it now.
    static func settled(_ root: ViewTree) -> [Node] {
        var tree = AnimationEnds.nodes(of: root)
        for _ in 0..<1000 {
            let state = settleResponses(0)
            if state == 0 { return tree }
            tree = AnimationEnds.nodes(of: root)
            if state == 1 { return tree }
        }
        unsupported = "The app keeps loading or changing by itself, so its screen never settles."
        return tree
    }

    #if VPHONE_EVENTUALLY
    /// Services the main run loop and rebuilds the screen until `done`. Returns false once time is up.
    static func wait(_ milliseconds: Int, on root: ViewTree, tree: inout [Node], until done: ([Node]) -> Bool) -> Bool {
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        var remaining = Double(milliseconds) / 1000
        let deadline = start + remaining
        #if VPHONE_COMBINE
        let end = CombineClock.shared.start(milliseconds: milliseconds)
        var last: Int?
        defer { CombineClock.shared.stop(at: last) }
        #endif
        var now = 0.0
        var answered = settleResponses(0) == 3
        if done(tree) { return true }
        while true {
            func turn(_ seconds: Double, until limit: Double) {
                _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: seconds))
                now = min(limit, (clock.systemUptime - start) * 1000)
                answered = settleResponses(Int32(now)) == 3
                tree = AnimationEnds.nodes(of: root)
            }
            #if VPHONE_COMBINE
            let due = CombineClock.shared.wait(before: end)
            let next = CombineClock.shared.next(before: end).map { Double(milliseconds) - Double(end - $0) / 1_000_000 }
            last = nil
            if due == 0, let next {
                // An answer that is due before Combine's next work arrives before it.
                answered = settleResponses(Int32(next)) == 3
                if answered { tree = AnimationEnds.nodes(of: root) } else { last = CombineClock.shared.fire { turn(0, until: next) } }
            } else {
                turn(min(remaining, due ?? 0.05, 0.05), until: next ?? Double(milliseconds))
            }
            #else
            turn(min(remaining, 0.05), until: Double(milliseconds))
            #endif
            if unsupported != nil || done(tree) { return true }
            remaining = deadline - clock.systemUptime
            #if VPHONE_COMBINE
            if CombineClock.shared.wait(before: end) != nil { remaining = 0.05; continue }
            #endif
            if now == Double(milliseconds) && !answered {
                return false
            }
        }
    }

    private static func waitForText(_ step: [String], on root: ViewTree, tree: inout [Node], trace: inout Trace) throws {
        guard let milliseconds = Int(step[2]), (1...60_000).contains(milliseconds) else {
            trace.failure = "Invalid eventually timeout"
            return
        }
        let target = step[1]
        func leaves(_ tree: [Node]) -> [Node] { tree.flatMap { $0.leaves() } }
        let clock = ProcessInfo.processInfo
        let start = clock.systemUptime
        if !wait(milliseconds, on: root, tree: &tree, until: { leaves($0).contains { $0.shows(target) } }) {
            trace.failure = "eventually \(target.debugDescription) timed out after \(milliseconds) ms; visible: \(leaves(tree).compactMap { $0.visibleText ?? $0.label })"
                + root.lostItems
        }
        let elapsed = Int((clock.systemUptime - start) * 1000)
        trace.frames.append(try Frame(step: trace.completed + 1, tree: tree, waitedMS: elapsed))
    }
    #endif

    private static func apply(_ steps: [[String]], on root: ViewTree, tree: inout [Node], trace: inout Trace) throws {
        for step in steps {
            if unsupported != nil { break }
            let op = step[0]
            let target = step[1]
            #if VPHONE_EVENTUALLY
            if op == "eventually" {
                try waitForText(step, on: root, tree: &tree, trace: &trace)
                if trace.failure != nil || unsupported != nil { break }
                trace.completed += 1
                continue
            }
            #endif
            if op == "did" {
                if let failure = SideEffects.missing(target, step[2]) {
                    trace.failure = failure
                    break
                }
                trace.completed += 1
                continue
            }
            if op == "appearance" {
                SideEffects.begin(step: trace.completed + 1)
                if let failure = Appearance.set(target, on: root) {
                    trace.failure = failure
                    break
                }
                tree = settled(root)
                trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                if unsupported != nil { break }
                trace.completed += 1
                continue
            }
            let leaves = tree.flatMap { $0.leaves() }
            if op == "expect" || op == "absent" {
                if leaves.contains(where: { $0.shows(target) }) != (op == "expect") {
                    trace.failure = "\(op) \(target.debugDescription); visible: \(leaves.compactMap { $0.visibleText ?? $0.label })"
                    if op == "expect" { trace.failure! += root.lostItems }
                    break
                }
            } else if ["swipe", "move", "scroll", "slide", "adjust", "pick", "taps", "press", "drag"].contains(op) {
                SideEffects.begin(step: trace.completed + 1)
                let failure = switch op {
                case "scroll": root.windowing.map { $0.perform(step, on: root) } ?? "Nothing to scroll: this screen has no list"
                case "swipe", "move": root.rowActions.map { $0.perform(step, in: tree) } ?? "Nothing to \(op): this screen has no list"
                case "taps", "press", "drag":
                    root.touching.map { $0.perform(step, in: tree, on: root) ?? "No view named \(target.debugDescription)" }
                        ?? "Nothing to \(op): this screen has no view with a gesture"
                default: root.adjusting.map { $0.perform(step, in: tree) } ?? "Nothing to \(op): this screen has no slider, stepper or picker"
                }
                if let failure {
                    trace.failure = failure
                    break
                }
                tree = settled(root)
                trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                if unsupported != nil { break }
            } else {
                if op == "tap", target == "vphone.dismiss" {
                    guard let dismiss = tree.first?.presentation?.dismiss else {
                        trace.failure = "No sheet or dialog can be dismissed"
                        break
                    }
                    SideEffects.begin(step: trace.completed + 1)
                    dismiss()
                    root.rowActions?.close()
                    tree = settled(root)
                    trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                    if unsupported != nil { break }
                    trace.completed += 1
                    continue
                }
                if op == "tap", let touching = root.touching {
                    SideEffects.begin(step: trace.completed + 1)
                    if let failure = touching.perform(step, in: tree, on: root) {
                        if let failure {
                            trace.failure = failure
                            break
                        }
                        root.rowActions?.close()
                        tree = settled(root)
                        trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                        if unsupported != nil { break }
                        trace.completed += 1
                        continue
                    }
                }
                let enabledOnly = op == "enterEnabled"
                let matches = leaves.filter {
                    ($0.tap != nil || $0.enter != nil || $0.kind == "progress" && op == "value") && ($0.identifier == target || $0.label == target || $0.title == target)
                        && (!enabledOnly || $0.disabled != true)
                }
                if op == "value", matches.isEmpty,
                   let found = root.adjusting?.value(of: target, in: tree) ?? root.touching?.value(of: target, in: tree).map({ .some($0) }) {
                    guard found == step[2] else {
                        trace.failure = "Expected \(step[2].debugDescription), got \(found?.debugDescription ?? "no value")"
                        break
                    }
                    trace.completed += 1
                    continue
                }
                guard matches.count == 1, let control = matches.first else {
                    let kind = enabledOnly ? "enabled control" : "control"
                    trace.failure = "Expected one \(kind) named \(target.debugDescription), found \(matches.count)" + (matches.isEmpty ? root.lostItems : "")
                    break
                }
                if op == "value" {
                    guard let value = control.value, value == step[2] else {
                        trace.failure = "Expected \(step[2].debugDescription), got \(control.value?.debugDescription ?? "no value")"
                        break
                    }
                } else {
                    guard control.disabled != true else {
                        trace.failure = "\(target) is disabled"
                        break
                    }
                    SideEffects.begin(step: trace.completed + 1)
                    if op == "tap", let tap = control.tap {
                        tap()
                    } else if op == "enter" || enabledOnly, let enter = control.enter {
                        enter(step[2])
                        // Leaving the field writes its text once more, as on Apple. A focused field is not left.
                        if control.focus == nil {
                            tree = root.nodes
                            enter(step[2])
                        }
                    } else {
                        trace.failure = "\(target) does not support \(op)"
                        break
                    }
                    root.rowActions?.close()
                    tree = settled(root)
                    trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                    if unsupported != nil { break }
                }
            }
            trace.completed += 1
        }
        if let unsupported { trace.failure = unsupported }
    }

    #if VPHONE_EVENTUALLY
    private static func sameScreen(_ previous: [Node], _ current: [Node]) -> Bool {
        previous.flatMap { $0.leaves() }.elementsEqual(current.flatMap { $0.leaves() }) {
            $0.kind == $1.kind && $0.title == $1.title && $0.identifier == $1.identifier && $0.label == $1.label &&
            $0.value == $1.value && $0.disabled == $1.disabled
        }
    }

    private static func live(_ root: ViewTree, requests: Int32, replies: Int32) throws {
        guard let input = fdopen(requests, "r") else { throw POSIXError(.EIO) }
        var line: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(line); fclose(input) }
        let output = FileHandle(fileDescriptor: replies, closeOnDealloc: true)
        var tree = settled(root)
        var trace = Trace(frames: [try Frame(step: 0, tree: tree)], failure: unsupported)
        while true {
            try output.write(contentsOf: Data((try trace.encoded() + "\n").utf8))
            let size = getline(&line, &capacity, input)
            if size < 0 {
                guard feof(input) != 0 else { throw POSIXError(.EIO) }
                try output.write(contentsOf: Data("done\n".utf8))
                return
            }
            guard trace.failure == nil, let line else { throw POSIXError(.EIO) }
            let step = try JSONDecoder().decode([String].self, from: Data(bytes: line, count: size))
            guard let op = step.first else { throw POSIXError(.EINVAL) }
            #if VPHONE_HOT
            let isPatched = op == "redraw"
            let current = isPatched ? root.redrawing { settled(root) } : settled(root)
            #else
            let current = settled(root)
            #endif
            trace.frames.removeAll(keepingCapacity: true)
            if ["tap", "enter", "enterEnabled", "swipe", "move", "scroll", "slide", "adjust", "pick", "taps", "press", "drag"].contains(op), !sameScreen(tree, current) {
                trace.failure = "Stale screen: content changed before the action. Restart exploration."
            } else {
                tree = current
                #if VPHONE_HOT
                try apply([isPatched ? ["absent", "\0"] : step], on: root, tree: &tree, trace: &trace)
                #else
                try apply([step], on: root, tree: &tree, trace: &trace)
                #endif
            }
            if trace.frames.isEmpty {
                trace.frames.append(try Frame(step: trace.completed, tree: current))
            }
        }
    }
    #endif

    static func run(_ view: any View) throws {
        let root = ViewTree(view)
        last = root
        Launch.finish(root)
        #if VPHONE_EVENTUALLY
        let args = CommandLine.arguments
        if args.count == 5, args[1] == "--swift-host-live",
           let requests = Int32(args[2]), let replies = Int32(args[3]) {
            #if VPHONE_FLOW
            return try Flow.run(root, requests: requests, replies: replies)
            #else
            return try live(root, requests: requests, replies: replies)
            #endif
        }
        #endif
        var input = ""
        while let line = readLine(strippingNewline: false) { input += line }
        let steps = try JSONDecoder().decode([[String]].self, from: Data(input.utf8))
        var tree = settled(root)
        var trace = Trace(frames: [try Frame(step: 0, tree: tree)])
        try apply(steps, on: root, tree: &tree, trace: &trace)
        let json = try trace.encoded()
        guard let file = fopen("trace.json", "w") else { throw POSIXError(.EIO) }
        let written = fputs(json, file)
        guard fclose(file) == 0, written >= 0 else { throw POSIXError(.EIO) }
    }
}
