import Foundation

/// Which elements a Maestro selector matches. The rules follow Filters.kt and IOSDriver.kt in Maestro 0d41142.
struct Selector: Decodable {
    var text: String?
    var id: String?
    var index: Int?
    var enabled: Bool?
    var checked: Bool?
    var focused: Bool?
}

/// One command from flow.py. `timeout` is in milliseconds.
struct FlowRequest: Decodable {
    var op: String
    var selector: Selector?
    var timeout: Int?
    var text: String?
    var count: Int?
    /// Points to scroll, negative towards the start.
    var scroll: Double?
    #if VPHONE_TESTS
    var leaf: LeafName?
    /// The number of a scroll view.
    var place: Int?
    var way: String?
    var seconds: Double?
    /// The first character to select, and the one after the last.
    var characters: [Int]?
    #endif
}

/// A leaf of the screen with everything a selector can match.
struct Element {
    var node: Node
    var identifier: String?
    var texts: [String]
    var isField: Bool { node.kind == "field" }
}

/// Text must match a pattern completely. Case is ignored, "." matches line breaks, and an invalid pattern is literal.
private struct Pattern {
    let source: String
    let regex: NSRegularExpression?

    init(_ source: String) {
        self.source = source
        let options: NSRegularExpression.Options = [.caseInsensitive, .dotMatchesLineSeparators, .anchorsMatchLines]
        let valid = (try? NSRegularExpression(pattern: source, options: options)) != nil
        let body = valid ? source : NSRegularExpression.escapedPattern(for: source)
        regex = try? NSRegularExpression(pattern: "\\A(?:\(body))\\z", options: options)
    }

    func matches(_ text: String) -> Bool {
        regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    func matches(anyOf texts: [String]) -> Bool {
        texts.contains { text in
            let line = text.replacingOccurrences(of: "\n", with: " ")
            return matches(text) || source == text || matches(line) || source == line
        }
    }

    func matches(identifier: String) -> Bool {
        let last = identifier.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return matches(identifier) || matches(String(last))
    }
}

@MainActor final class Flow {
    /// The text field tapped last. The host rebuilds its views, so this finds the field again by its place.
    struct Focus {
        let name: String
        let place: Int
        let screen: [String]
        var otherTaps = false
    }

    enum Lookup {
        case field(Int)
        case none(String)
    }

    enum Outcome {
        case done(note: String? = nil)
        case unmet(String)
    }

    let root: ViewTree
    var tree: [Node]
    var focus: Focus?
    #if VPHONE_TESTS
    /// The characters of the field with the focus that are selected. The next text replaces them.
    var selected = 0..<0
    #endif

    private init(_ root: ViewTree) {
        self.root = root
        tree = Host.settled(root)
    }

    static func run(_ root: ViewTree, requests: Int32, replies: Int32) throws {
        guard let input = fdopen(requests, "r") else { throw POSIXError(.EIO) }
        defer { fclose(input) }
        let output = FileHandle(fileDescriptor: replies, closeOnDealloc: true)
        let flow = Flow(root)
        var line: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(line) }
        var outcome = Outcome.done()
        var waited: Int?
        while true {
            // completed is 1 if the command worked, 0 if it did not, and -1 if the host cannot go on.
            var reply = Trace(frames: [try Frame(step: 0, tree: flow.tree, waitedMS: waited)], completed: 1)
            switch outcome {
            case .done(let note): reply.failure = note
            case .unmet(let reason): (reply.completed, reply.failure) = (0, reason)
            }
            if let unsupported = Host.unsupported { (reply.completed, reply.failure) = (-1, unsupported) }
            var json = try reply.encoded()
            #if VPHONE_TESTS
            if let place = flow.focusedPlace { json = String(json.dropLast()) + ",\"focused\":\(place)}" }
            #endif
            try output.write(contentsOf: Data((json + "\n").utf8))
            let size = getline(&line, &capacity, input)
            guard size >= 0, let line else {
                guard feof(input) != 0 else { throw POSIXError(.EIO) }
                return
            }
            let request = try JSONDecoder().decode(FlowRequest.self, from: Data(bytes: line, count: size))
            let start = ProcessInfo.processInfo.systemUptime
            flow.tree = Host.settled(root)
            outcome = Host.unsupported == nil ? try flow.perform(request) : .done()
            waited = request.timeout.map { _ in Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        }
    }

    private func perform(_ request: FlowRequest) throws -> Outcome {
        let timeout = request.timeout ?? 0
        switch request.op {
        case "look": return .done()
        case "scroll":
            if let selector = request.selector, find(selector, timeout) == nil { return .unmet("no such element. \(visible)") }
            return scroll(request.scroll ?? 0) ? .done() : .done(note: "Nothing to scroll in that direction")
        case "find" where request.scroll != nil: return seek(try selector(request), timeout, by: request.scroll!)
        case "find":
            return find(try selector(request), timeout) == nil ? .unmet("no such element. \(visible)") : .done()
        case "gone": return gone(try selector(request), timeout)
        case "tap": return tap(try selector(request), timeout, times: request.count ?? 1)
        case "type": return edit { $0 + (request.text ?? "") }
        case "erase": return edit { String($0.dropLast(request.count ?? 50)) }
        case "submit":
            if case .field(let place) = focusedField(tree), elements(tree)[place].node.disabled != true {
                let field = elements(tree)[place].node
                if !field.submits { return edit { $0 + "\n" } }
                field.pressReturn(in: root)
            }
            focus = nil
            tree = Host.settled(root)
            return .done()
        case "hide":
            if case .field(let place) = focusedField(tree) { elements(tree)[place].node.focus?.active = false }
            focus = nil
            tree = Host.settled(root)
            return .done()
        case "back":
            guard let back = elements(tree).first(where: { $0.identifier == "vphone.back" })?.node.tap else {
                return .unmet("this screen has no Back button. \(visible)")
            }
            press(back)
            return .done()
        #if VPHONE_TESTS
        default: return try play(request)
        #else
        default: throw POSIXError(.EINVAL)
        #endif
        }
    }

    private func selector(_ request: FlowRequest) throws -> Selector {
        guard let selector = request.selector else { throw POSIXError(.EINVAL) }
        return selector
    }

    private var visible: String {
        let texts = elements(tree).compactMap { $0.texts.first }
        return "Visible: \(texts.prefix(50))" + (texts.count > 50 ? " and \(texts.count - 50) more" : "")
    }

    /// Elements in reading order. A leaf without an identifier takes the one of the nearest group around it.
    func elements(_ nodes: [Node], disabled: Bool = false, group: String? = nil, tap: (() -> Void)? = nil) -> [Element] {
        nodes.flatMap { node -> [Element] in
            let disabled = disabled || node.disabled == true
            if let children = node.children {
                return elements(children, disabled: disabled, group: node.identifier ?? group, tap: node.tap ?? tap)
            }
            return node.leaves(disabled: disabled, tap: tap).compactMap { leaf in
                guard leaf.title != nil || leaf.label != nil else { return nil }
                var texts = [leaf.label, leaf.title].compactMap { $0 }
                if leaf.kind == "field", let value = leaf.value, !value.isEmpty { texts.insert(value, at: 0) }
                return Element(node: leaf, identifier: leaf.identifier ?? group, texts: texts)
            }
        }
    }

    private func matching(_ selector: Selector) -> ([Node]) -> [(offset: Int, element: Element)] {
        let text = selector.text.map(Pattern.init)
        let id = selector.id.map(Pattern.init)
        return { [self] nodes in
            let all = elements(nodes)
            var focused: Int?
            if selector.focused != nil, case .field(let place) = focusedField(nodes) { focused = place }
            let found = all.enumerated().filter { place, element in
                if let text, !text.matches(anyOf: element.texts) { return false }
                if let id, !(element.identifier.map(id.matches(identifier:)) ?? false) { return false }
                if let enabled = selector.enabled, enabled == (element.node.disabled == true) { return false }
                if let checked = selector.checked,
                   checked != (element.node.kind == "toggle" && element.node.value == "on") { return false }
                if let expected = selector.focused, expected != (place == focused) { return false }
                return true
            }.map { (offset: $0.offset, element: $0.element) }
            guard let index = selector.index else { return found }
            let place = index < 0 ? found.count + index : index
            return found.indices.contains(place) ? [found[place]] : []
        }
    }

    private func find(_ selector: Selector, _ timeout: Int) -> (offset: Int, element: Element)? {
        let match = matching(selector)
        guard Host.wait(timeout, on: root, tree: &tree, until: { !match($0).isEmpty }) else { return nil }
        return match(tree).first
    }

    /// Returns whether anything moved.
    private func scroll(_ points: Double) -> Bool {
        guard let windowing = root.windowing, let before = windowing.place else { return false }
        _ = windowing.perform(["scroll", "\(points)"], on: root)
        tree = Host.settled(root)
        return windowing.place != before
    }

    /// Scrolls until the element shows. At the end it waits there, since the app may still add it.
    private func seek(_ selector: Selector, _ timeout: Int, by points: Double) -> Outcome {
        let end = ProcessInfo.processInfo.systemUptime + Double(timeout) / 1000
        while find(selector, 0) == nil {
            if Host.unsupported != nil { return .done() }
            let left = Int((end - ProcessInfo.processInfo.systemUptime) * 1000)
            if left > 0, scroll(points) { continue }
            return find(selector, max(0, left)) == nil ? .unmet("no such element. \(visible)") : .done()
        }
        return .done()
    }

    /// Like Maestro, an element is gone once it could not be found for half a second.
    private func gone(_ selector: Selector, _ timeout: Int) -> Outcome {
        let match = matching(selector)
        let clock = ProcessInfo.processInfo
        let end = clock.systemUptime + Double(timeout) / 1000
        repeat {
            if !Host.wait(500, on: root, tree: &tree, until: { !match($0).isEmpty }) || Host.unsupported != nil {
                return .done()
            }
            let left = Int((end - clock.systemUptime) * 1000)
            if left <= 0 || !Host.wait(left, on: root, tree: &tree, until: { match($0).isEmpty }) { break }
        } while clock.systemUptime < end && Host.unsupported == nil
        return .unmet("the element is still visible. \(visible)")
    }

    func press(_ action: () -> Void) {
        action()
        focus?.otherTaps = true
        tree = Host.settled(root)
    }

    private func tap(_ selector: Selector, _ timeout: Int, times: Int) -> Outcome {
        for count in 0..<times {
            guard let (place, element) = find(selector, count == 0 ? timeout : 0) else {
                if Host.unsupported != nil { return .done() }
                if count > 0 { return .done(note: "the element was gone after \(count) of \(times) taps") }
                return .unmet("no such element. \(visible)")
            }
            let node = element.node
            let name = (node.title ?? "").debugDescription
            if node.disabled == true { return .done(note: "\(name) is disabled, so the tap did nothing") }
            if element.isField {
                let earlier = elements(tree)[..<place].filter(\.isField).count
                node.tap?()
                tree = Host.settled(root)
                focus = Focus(name: name, place: earlier, screen: outline(tree))
            } else if let touching = root.touching, touching.tap(node, on: root) {
                press {}
            } else if let action = node.tap {
                press(action)
            } else {
                return .done(note: "\(name) has no action, so the tap did nothing")
            }
        }
        return .done()
    }

    /// Titles, Back and fields. A change means that another screen or form took the place of the tapped one.
    func outline(_ nodes: [Node]) -> [String] {
        nodes.flatMap { node -> [String] in
            var parts = node.navigationTitle.map { ["title", $0] } ?? []
            if node.identifier == "vphone.back" { parts.append("back") }
            if node.kind == "field" { parts += ["field", node.title ?? "", node.identifier ?? ""] }
            return parts + outline(node.children ?? [])
        }
    }

    /// Where typed text goes: the field the app itself focuses, or else the one tapped last.
    func focusedField(_ nodes: [Node]) -> Lookup {
        let all = elements(nodes)
        if let place = all.firstIndex(where: { $0.node.focus?.active == true }) { return .field(place) }
        guard let focus else { return .none("tap a text field first") }
        let fields = all.indices.filter { all[$0].isField }
        guard focus.screen == outline(nodes), fields.indices.contains(focus.place) else {
            return .none("the screen changed after \(focus.name) was tapped. Tap the field again")
        }
        let field = all[fields[focus.place]].node
        if field.focus != nil { return .none("the app moved the focus away from \(focus.name). Tap the field again") }
        let twins = fields.filter { all[$0].node.title == field.title && all[$0].node.identifier == field.identifier }
        if focus.otherTaps && twins.count > 1 {
            return .none("several fields are named \(focus.name), and something else was tapped since. Tap the field again")
        }
        return .field(fields[focus.place])
    }

    func edit(_ change: (String) -> String) -> Outcome {
        switch focusedField(tree) {
        case .none(let reason): return .unmet("no text field has the focus: \(reason)")
        case .field(let place):
            let field = elements(tree)[place].node
            guard field.disabled != true, let enter = field.enter else {
                return .unmet("\((field.title ?? "").debugDescription) is disabled")
            }
            enter(change(field.value ?? ""))
            tree = Host.settled(root)
            return .done()
        }
    }
}
