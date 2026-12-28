import Foundation

/// A leaf of the screen as its JSON describes it, and its place among equal ones.
struct LeafName: Decodable {
    var kind: String
    var title: String?
    var label: String?
    var identifier: String?
    var place: Int
}

/// What a UI test does. ui_session.py has found the element, and names the leaf that is under the finger there.
extension Flow {
    func play(_ request: FlowRequest) throws -> Outcome {
        if !["idle", "change", "write"].contains(request.op) { selected = 0..<0 }
        switch request.op {
        case "idle":
            rest()
            return .done()
        case "change":
            let before = Node.text(of: tree)
            _ = Host.wait(request.timeout ?? 0, on: root, tree: &tree) { Node.text(of: $0) != before }
            return .done()
        case "write": return write(request.text ?? "")
        case "pan":
            guard let place = request.place, let panning = root.panning else { return .done(note: "Nothing to scroll here") }
            let failure = panning.perform(["pan", "\(place)", "by \(request.way ?? "0 0")"], in: tree, on: root)
            panning.end(speed: (0, 0), on: root)
            return finish(failure)
        case "dismiss":
            guard let dismiss = tree.first?.presentation?.dismiss else { return .done(note: "Nothing to dismiss") }
            dismiss()
            root.rowActions?.close()
            return finish(nil)
        default: break
        }
        guard let name = request.leaf else { throw POSIXError(.EINVAL) }
        let leaves = tree.flatMap { $0.leaves() }.filter {
            $0.kind == name.kind && $0.title == name.title && $0.label == name.label && $0.identifier == name.identifier
        }
        guard leaves.indices.contains(name.place) else { return .unmet("the screen changed") }
        let leaf = leaves[name.place], called = name.label ?? name.title ?? name.identifier ?? ""
        switch request.op {
        case "touch":
            for _ in 0..<(request.count ?? 1) { touch(leaf) }
            return finish(nil)
        case "twice":
            if leaf.kind == "field" {
                if case .field(let place) = focusedField(tree), place == self.place(of: leaf, name) {} else { touch(leaf) }
                if let range = request.characters, range.count == 2 { selected = range[0]..<range[1] }
                return finish(nil)
            }
            if let failure = root.touching?.perform(["taps", called, "2"], in: tree, on: root), failure == nil { return finish(nil) }
            touch(leaf)
            return try play(FlowRequest(op: "touch", leaf: name))
        case "press":
            if let failure = root.touching?.perform(["press", called, "\(request.seconds ?? 0)"], in: tree, on: root) { return finish(failure) }
            touch(leaf)
            return finish(nil)
        case "drag":
            guard let failure = root.touching?.perform(["drag", called, request.way ?? "0 0"], in: tree, on: root) else { return .done(note: "Nothing there takes a drag") }
            return finish(failure)
        case "page":
            guard let turn = tree.lazy.compactMap({ $0.page(showing: called) }).first else { return .done(note: "Nothing there takes a swipe") }
            return finish(turn(["swipe", called, request.way ?? ""]) ?? nil)
        case "row":
            let names = [name.title, name.label, name.identifier].compactMap { $0 }
            return finish(names.contains { swipeRow($0, request.way ?? "") } ? nil : "The row has no actions there")
        case "slide", "pick":
            guard let adjusting = root.adjusting else { return .unmet("it can't be adjusted") }
            return finish(adjusting.perform([request.op, called, request.text ?? ""], in: tree))
        default: throw POSIXError(.EINVAL)
        }
    }

    private func swipeRow(_ name: String, _ way: String) -> Bool {
        root.rowActions.map { $0.perform(["swipe", name, way], in: tree) == nil } ?? false
    }

    /// The place of the field with the focus among all fields.
    var focusedPlace: Int? {
        guard case .field(let place) = focusedField(tree) else { return nil }
        return elements(tree)[..<place].filter(\.isField).count
    }

    private func finish(_ failure: String?) -> Outcome {
        tree = Host.settled(root)
        rest()
        return failure.map(Outcome.unmet) ?? .done()
    }

    /// XCTest waits until the app is idle before it looks or acts.
    private func rest() {
        let end = ProcessInfo.processInfo.systemUptime + 2
        while Host.unsupported == nil, ProcessInfo.processInfo.systemUptime < end {
            let before = Node.text(of: tree)
            if !Host.wait(30, on: root, tree: &tree, until: { Node.text(of: $0) != before }) { return }
        }
    }

    private func place(of leaf: Node, _ name: LeafName) -> Int? {
        elements(tree).indices.filter {
            let node = elements(tree)[$0].node
            return node.kind == name.kind && node.title == name.title && node.label == name.label && node.identifier == name.identifier
        }.dropFirst(name.place).first
    }

    private func touch(_ leaf: Node) {
        if leaf.disabled == true { return }
        if leaf.kind == "field" {
            let fields = elements(tree).filter(\.isField).map(\.node)
            leaf.tap?()
            tree = Host.settled(root)
            let place = fields.firstIndex { $0.title == leaf.title && $0.identifier == leaf.identifier && $0.label == leaf.label && $0.value == leaf.value } ?? 0
            focus = Focus(name: (leaf.title ?? "").debugDescription, place: place, screen: outline(tree))
        } else if let touching = root.touching, touching.tap(leaf, on: root) {
            press {}
        } else if let action = leaf.tap {
            press(action)
        }
        if leaf.kind != "field" { root.rowActions?.close(); tree = Host.settled(root) }
    }

    /// Types into the field with the focus. A return submits, or starts a line where text has several.
    private func write(_ text: String) -> Outcome {
        var run = ""
        func flush() -> Outcome {
            defer { run = "" }
            if run.isEmpty { return .done() }
            let range = selected
            selected = 0..<0
            return edit { text in
                // What was typed goes where the selection was, and otherwise at the end.
                var isSelected = !range.isEmpty && range.upperBound <= text.count
                var before = isSelected ? String(text.prefix(range.lowerBound)) : text
                let after = isSelected ? text.dropFirst(range.upperBound) : ""
                for letter in run {
                    let isDelete = letter == "\u{8}"
                    if isDelete, !isSelected { _ = before.popLast() }
                    isSelected = false
                    if !isDelete { before.append(letter) }
                }
                return before + after
            }
        }
        for letter in text {
            guard letter.isNewline else { run.append(letter); continue }
            if case .unmet(let reason) = flush() { return .unmet(reason) }
            guard case .field(let place) = focusedField(tree) else { return .unmet("no text field has the focus") }
            let field = elements(tree)[place].node
            if !field.submits { run = "\n"; continue }
            field.pressReturn(in: root)
            focus = nil
            tree = Host.settled(root)
        }
        if case .unmet(let reason) = flush() { return .unmet(reason) }
        rest()
        return .done()
    }
}
