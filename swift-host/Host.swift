import FoundationEssentials
import Glibc
#if VPHONE_TIMERS
@_spi(Checks) import Combine
@_silgen_name("swift_host_rest") private func drainTasks() -> Int32
#elseif VPHONE_COMBINE
import Combine
#endif

@_silgen_name("swift_host_start") private func startResponses()
@_silgen_name("swift_host_settle") private func settleResponses(_ elapsed: Int32) -> Int32
#if VPHONE_EVENTUALLY
@_silgen_name("swift_host_turn") private func turnMainLoop(_ seconds: Double)
#endif
@_silgen_name("swift_host_note") private func responsesNote(_ kind: Int32) -> UnsafePointer<CChar>?

@preconcurrency @MainActor public protocol App {
    associatedtype Body: Scene
    init()
    @SceneBuilder var body: Body { get }
}

extension App {
    public static func main() throws {
        Host.start()
        try Host.run(Launch.root(AppRoot(app: Self())))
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
    var motionJSON: String?
    var filmJSON: String?

    @MainActor init(step: Int, tree: [Node], waitedMS: Int? = nil) throws {
        self.step = step
        #if VPHONE_EVENTUALLY
        Host.last?.panning?.number(tree)
        #endif
        treeJSON = try Node.json(of: Host.last?.touching?.picture(tree) ?? tree)
        self.waitedMS = waitedMS
        #if VPHONE_EVENTUALLY
        if !Motion.films { motionJSON = Motion.current?.moment(tree) }
        #endif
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
            if let motion = frame.motionJSON { json += ",\"motion\":" + motion }
            if let film = frame.filmJSON { json += ",\"film\":" + film }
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
        try json.appendOrdered(nodes, isRoot: true)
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

    mutating func appendFont(_ node: Node) throws {
        if let font = node.font {
            self += ",\"font\":\"\(font.rawValue)\""
            if let (size, weight) = font.exact {
                try appendNumber("fontSize", size)
                self += ",\"fontWeight\":\(weight.rawValue)"
            }
            if font.design != .default { self += ",\"fontDesign\":\"\(font.design.rawValue)\"" }
            if font.isItalic { self += ",\"italic\":true" }
            if let name = font.name {
                self += ",\"fontName\":" + (try quoted(name))
                if font.scaling != .body { self += ",\"fontScale\":\"\(font.scaling?.rawValue ?? "fixed")\"" }
            }
        }
    }
}

/// Turns a page as a finger does that no gesture takes. iOS stays after 30 points and turns after 190. What it does between is a guess.
@MainActor private func drag(_ way: String, _ turn: (Int) -> Void) -> String? {
    let numbers = way.split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
    guard 2...3 ~= numbers.count, numbers.allSatisfy({ abs($0) <= 100_000 }), numbers.count == 2 || numbers[2] >= 0 else {
        return "drag takes how far to the right and down, such as \"60 20\", not \(way.debugDescription)"
    }
    if abs(numbers[0]) >= 100, abs(numbers[0]) > abs(numbers[1]) { turn(numbers[0] < 0 ? 1 : -1) }
    return nil
}

@_cdecl("swift_host_load_codecs")
func loadCodecs() {
    _ = try? JSONDecoder().decode([[String]].self, from: Data("[[\"\"]]".utf8))
}

extension Node {
    fileprivate var visibleText: String? { kind == "field" && value != "" ? value : title }

    func shows(_ text: String) -> Bool {
        visibleText == text || label == text || parts?.joined().contains { $0.leaves().contains { $0.shows(text) } } == true
            || content?.contains { $0.leaves().contains { $0.shows(text) } } == true
    }

    /// What turns the innermost page that shows this text.
    func page(showing text: String) -> ((Int) -> Void)? {
        guard !isHidden else { return nil }
        return children?.lazy.compactMap { $0.page(showing: text) }.first
            ?? (turnPage != nil && leaves().contains { $0.shows(text) } ? turnPage : nil)
    }

    func leaves(disabled parent: Bool = false, tap outer: (() -> Void)? = nil) -> [Node] {
        if isHidden || isRedacted == true { return [] }
        let disabled = parent || self.disabled == true
        let tap = isControl ? nil : self.tap ?? outer
        // What was added after the tap gesture is not part of it.
        let count = self.tap == nil ? steps.count : labelSteps ?? steps.count
        var behind: [Node] = [], front: [Node] = []
        func inside(_ nodes: [Node], after index: Int, tap: (() -> Void)?) -> [Node] {
            let leaves = nodes.flatMap { $0.leaves(disabled: disabled, tap: tap) }
            let marks = steps[index...].filter(\.isPlace)
            if marks.isEmpty { return leaves }
            return leaves.map { leaf in
                var leaf = leaf
                leaf.steps += marks
                return leaf
            }
        }
        if ordered {
            for (i, step) in steps.enumerated().reversed() {
                if case .behind(let nodes, _) = step { behind += inside(nodes, after: i, tap: i < count ? tap : outer) }
            }
            for (i, step) in steps.enumerated() {
                if case .front(let nodes, _) = step { front += inside(nodes, after: i, tap: i < count ? tap : outer) }
            }
        }
        if let children {
            var leaves = inside(children, after: 0, tap: tap)
            // The badge of a row such as a `Label` is the value of its text.
            if let badge, let text = leaves.firstIndex(where: { !$0.isSymbol }), leaves[text].badge == nil { leaves[text].badge = badge }
            return behind + leaves + front
        }
        var leaf = self
        leaf.disabled = disabled
        if !isControl { leaf.tap = tap }
        if let content, text.contains(where: { $0.key == "holdsOthers" }) { front = inside(content, after: 0, tap: nil).filter { $0.isControl || $0.tap != nil } + front }
        return behind + [leaf] + front
    }
}

@MainActor enum Host {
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
    fileprivate static var last: ViewTree?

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
        let moment = Motion.clock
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
                turnMainLoop(seconds)
                now = min(limit, (clock.systemUptime - start) * 1000)
                Motion.clock = max(Motion.clock, moment + now / 1000)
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

    #if VPHONE_TIMERS
    private static func jump(_ milliseconds: Int, on root: ViewTree, tree: inout [Node],
                             until done: ([Node]) -> Bool) -> (Bool, Int) {
        if done(tree) { return (true, 0) }
        let clock = CombineClock.shared
        let start = CheckClock.elapsed
        let end = start + milliseconds * 1_000_000
        let moment = Motion.clock
        var now = start
        while true {
            turnMainLoop(0)
            _ = drainTasks()
            tree = AnimationEnds.nodes(of: root)
            if unsupported != nil || done(tree) { return (true, (now - start) / 1_000_000) }
            if let due = CheckClock.next() {
                now = min(end, due)
                Motion.clock = moment + Double(now - start) / 1e9
                clock.stop(at: now)
                guard due <= end else { return (false, milliseconds) }
                _ = clock.fire {}
            } else {
                guard now < end else { return (false, milliseconds) }
                let real = ProcessInfo.processInfo
                let before = real.systemUptime
                turnMainLoop(min(Double(end - now) / 1e9, 0.05))
                now = min(end, now + Int((real.systemUptime - before) * 1e9), CheckClock.next() ?? end)
                Motion.clock = moment + Double(now - start) / 1e9
                clock.stop(at: now)
            }
        }
    }
    #endif

    private static func waitForText(_ step: [String], on root: ViewTree, tree: inout [Node], trace: inout Trace) throws {
        guard let milliseconds = Int(step[2]), (1...60_000).contains(milliseconds) else {
            trace.failure = "Invalid eventually timeout"
            return
        }
        let target = step[1]
        func leaves(_ tree: [Node]) -> [Node] { tree.flatMap { $0.leaves() } }
        func matches(_ nodes: [Node]) -> Bool { leaves(nodes).contains { $0.shows(target) } }
        func check() -> (Bool, Int) {
            #if VPHONE_TIMERS
            if CheckClock.enabled { return jump(milliseconds, on: root, tree: &tree, until: matches) }
            #endif
            let clock = ProcessInfo.processInfo
            let start = clock.systemUptime
            let found = wait(milliseconds, on: root, tree: &tree, until: matches)
            return (found, Int((clock.systemUptime - start) * 1000))
        }
        let (found, elapsed) = check()
        if !found {
            trace.failure = "eventually \(target.debugDescription) timed out after \(milliseconds) ms; visible: \(leaves(tree).compactMap { $0.visibleText ?? $0.label })"
                + root.lostItems
        }
        trace.frames.append(try Frame(step: trace.completed + 1, tree: tree, waitedMS: elapsed))
    }
    #endif

    #if VPHONE_EVENTUALLY
    /// Steps that change nothing and take no time.
    private static let looksOnly: Set<String> = ["expect", "absent", "value", "did"]

    /// The change of the next step stays at its start if a `pump` comes before any other action.
    private static func holdIfPumped(_ later: ArraySlice<[String]>) {
        guard let motion = Motion.current else { return }
        if Motion.films {
            if Motion.asks {
                motion.hold(false)
                motion.finish()
            }
            return motion.hold(Motion.filming)
        }
        motion.hold(later.first { !looksOnly.contains($0[0]) }?[0] == "pump")
        if !motion.holds { motion.finish() }
    }
    #endif

    private static func apply(_ steps: [[String]], on root: ViewTree, tree: inout [Node], trace: inout Trace) throws {
        for (index, step) in steps.enumerated() {
            if unsupported != nil { break }
            let op = step[0]
            let target = step[1]
            if op != "pointer", op != "spread", root.touching?.cancel(on: root) == true { tree = settled(root) }
            #if VPHONE_EVENTUALLY
            if let motion = Motion.current {
                if op == "pump" {
                    SideEffects.begin(step: trace.completed + 1)
                    tree = motion.pump(Double(target) ?? 0) { settled(root) }
                    trace.frames.append(try Frame(step: trace.completed + 1, tree: tree))
                    if unsupported != nil { break }
                    trace.completed += 1
                    continue
                }
                if Motion.films, op == "eventually" || ["pointer", "spread"].contains(op) && !step[2].hasPrefix("end ") && !step[2].hasPrefix("cancel ")
                    || op == "pan" && !step[2].hasPrefix("end") {
                    motion.hold(false)
                    motion.finish()
                } else if !looksOnly.contains(op) { holdIfPumped(steps[(index + 1)...]) }
            } else if op == "pump" {
                trace.failure = "This session finishes every animation at once, so it has no moment to show for pump. Use pump in a check, or in explore without --live."
                break
            }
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
            } else if ["swipe", "move", "scroll", "slide", "adjust", "pick", "taps", "press", "drag", "pinch", "rotate", "pointer", "spread", "pan"].contains(op) {
                SideEffects.begin(step: trace.completed + 1)
                let failure: String?
                switch op {
                case "scroll": failure = root.windowing.map { $0.perform(step, on: root) } ?? "Nothing to scroll: this screen has no list"
                #if VPHONE_EVENTUALLY
                case "pan": failure = root.panning.map { $0.perform(step, in: tree, on: root) } ?? "Nothing to pan: this screen has no list or scroll view"
                #endif
                case "swipe", "move": failure = root.rowActions.map { $0.perform(step, in: tree) } ?? "Nothing to \(op): this screen has no list with actions"
                case "taps", "press", "drag", "pinch", "rotate", "pointer", "spread":
                    if let played = root.touching?.perform(step, in: tree, on: root) {
                        failure = played
                    } else if op == "drag", let turn = tree.lazy.compactMap({ $0.page(showing: target) }).first {
                        failure = drag(step[2], turn)
                    } else {
                        failure = root.touching == nil ? "Nothing to \(op): this screen has no view with a gesture"
                            : "Expected one view with a gesture named \(target.debugDescription), found 0"
                    }
                default: failure = root.adjusting.map { $0.perform(step, in: tree) } ?? "Nothing to \(op): this screen has no slider, stepper or picker"
                }
                if let failure {
                    guard op == "swipe", let turn = tree.lazy.compactMap({ $0.page(showing: target) }).first else {
                        trace.failure = failure
                        break
                    }
                    turn(step[2] == "left" ? 1 : -1)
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
                    ($0.tap != nil || $0.enter != nil || op == "value" && ($0.value != nil || $0.badge != nil || ["progress", "dots"].contains($0.kind))) && ($0.identifier == target || $0.label == target || $0.title == target)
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
                // The comparison with Apple's recordings taps the second of two equal names with ["tap", name, "2"].
                let place = op == "tap" && step.count == 3 ? Int(step[2]) ?? 0 : matches.count == 1 ? 1 : 0
                guard matches.indices.contains(place - 1) else {
                    let kind = enabledOnly ? "enabled control" : "control"
                    trace.failure = "Expected one \(kind) named \(target.debugDescription), found \(matches.count)" + (matches.isEmpty ? root.lostItems : "")
                    break
                }
                let control = matches[place - 1]
                if op == "value" {
                    let value = control.badge.map { $0.spoken ?? $0.text } ?? (control.isTab || control.isSelected ? nil : control.value) ?? (control.isSelected ? "selected" : nil)
                    guard value == step[2] else {
                        trace.failure = "Expected \(step[2].debugDescription), got \(value?.debugDescription ?? "no value")"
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
                    } else if op == "submit", control.submits {
                        control.pressReturn(in: root)
                    } else if op == "submit", control.enter != nil {
                        trace.failure = "Return adds a line to \(target) instead of submitting it. Enter the text with its line breaks"
                        break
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

    /// Films what moves now, and leaves the app where that ends.
    private static func film(_ root: ViewTree, _ tree: inout [Node]) -> String? {
        guard let motion = Motion.current, motion.holds else { return nil }
        let film = motion.film(tree) { settled(root) }
        motion.hold(false)
        motion.finish()
        tree = settled(root)
        return film
    }

    private static func live(_ root: ViewTree, requests: Int32, replies: Int32) throws {
        guard let input = fdopen(requests, "r") else { throw POSIXError(.EIO) }
        var line: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(line); fclose(input) }
        guard let output = fdopen(replies, "w") else { throw POSIXError(.EIO) }
        var tree = settled(root)
        let start = film(root, &tree)
        var trace = Trace(frames: [try Frame(step: 0, tree: tree)], failure: unsupported)
        trace.frames[0].filmJSON = start
        while true {
            guard fputs(try trace.encoded() + "\n", output) >= 0, fflush(output) == 0 else { throw POSIXError(.EIO) }
            let size = getline(&line, &capacity, input)
            if size < 0 {
                guard feof(input) != 0 else { throw POSIXError(.EIO) }
                guard fputs("done\n", output) >= 0, fclose(output) == 0 else { throw POSIXError(.EIO) }
                return
            }
            guard trace.failure == nil, let line else { throw POSIXError(.EIO) }
            var step = try JSONDecoder().decode([String].self, from: Data(bytes: line, count: size))
            if Motion.asks {
                Motion.filming = step.first == "film"
                if Motion.filming { step.removeFirst() }
            }
            guard let op = step.first else { throw POSIXError(.EINVAL) }
            #if VPHONE_HOT
            let isPatched = op == "redraw"
            let current = isPatched ? root.redrawing { settled(root) } : settled(root)
            #else
            let current = settled(root)
            #endif
            trace.frames.removeAll(keepingCapacity: true)
            if ["tap", "enter", "enterEnabled", "submit", "swipe", "move", "scroll", "slide", "adjust", "pick", "taps", "press", "drag", "pinch", "rotate", "pointer", "spread", "pan"].contains(op), !sameScreen(tree, current) {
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
            if trace.failure == nil, Motion.current?.holds == true, let last = trace.frames.popLast() {
                let film = film(root, &tree)
                trace.failure = unsupported
                trace.frames.append(try Frame(step: last.step, tree: tree, waitedMS: last.waitedMS))
                trace.frames[trace.frames.count - 1].filmJSON = film
            }
        }
    }
    #endif

    static func run(_ view: any View) throws {
        let root = ViewTree(view)
        last = root
        #if VPHONE_EVENTUALLY
        let args = CommandLine.arguments
        if args.count == 5, args[1] == "--swift-host-live",
           let requests = Int32(args[2]), let replies = Int32(args[3]) {
            if Motion.films {
                Motion.current = Motion(root)
                Motion.current?.hold(Motion.filming)
            }
            Launch.finish(root)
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
        #if VPHONE_EVENTUALLY
        if steps.contains(where: { $0[0] == "pump" }) {
            Motion.current = Motion(root)
            holdIfPumped(steps[...])
        }
        #endif
        Launch.finish(root)
        var tree = settled(root)
        var trace = Trace(frames: [try Frame(step: 0, tree: tree)])
        try apply(steps, on: root, tree: &tree, trace: &trace)
        let json = try trace.encoded()
        guard let file = fopen("trace.json", "w") else { throw POSIXError(.EIO) }
        let written = fputs(json, file)
        guard fclose(file) == 0, written >= 0 else { throw POSIXError(.EIO) }
    }
}
