extension Toucher {
    struct Pointer {
        let target: String
        var listeners: [Listener]
        var play: Play
        var time = -1.0
        var elapsed = 0.0
        #if VPHONE_EVENTUALLY
        /// Whether the finger scrolls, once it moved far enough to tell, and how far that was.
        var scrolls: Bool?
        /// Whether a drag is among the gestures. It keeps the finger even as a simultaneous one, as on iOS.
        var drags = false
        var slack = (x: 0.0, y: 0.0)
        #endif
    }

    func picture(_ nodes: [Node]) -> [Node] {
        zones(nodes) { _, _ in }
    }

    private func zones(_ nodes: [Node], found: (Target, TouchMark) -> Void) -> [Node] {
        var number = 0
        func draw(_ nodes: [Node], inside outer: [LayoutStep], parent: (Int, TouchMark)?) -> [Node] {
            nodes.map { raw in
                var node = raw
                guard !node.isHidden, node.isRedacted != true else { return node }
                let marks = node.steps.filter(\.isPlace) + outer
                var target = node
                target.steps += outer
                guard !target.marks.contains(where: { $0.rank == .blocks }) else { return node }
                var space = parent
                func zone(_ mark: TouchMark, relativeTo ancestor: Int? = nil) -> LayoutStep {
                    number += 1
                    found(Target(node: target, name: nil), mark)
                    let waits = target.marks.flatMap(\.waits).filter { $0 > 0 && $0 <= 3600 }.map { Int(($0 * 1000).rounded(.up)) }
                    return .effect("[\"pointer\",\(number),\(ancestor ?? number),\(waits)]")
                }
                for index in raw.steps.indices.reversed() {
                    switch raw.steps[index] {
                    case .front(let children, let alignment), .behind(let children, let alignment):
                        let inside = raw.steps[(index + 1)...].filter(\.isPlace) + outer
                        let layer = draw(children, inside: inside, parent: space)
                        if case .front = raw.steps[index] { node.steps[index] = .front(layer, alignment) }
                        else { node.steps[index] = .behind(layer, alignment) }
                    case .place(let mark):
                        guard space?.0 == parent?.0, let mark = mark as? TouchMark,
                              let kinds = mark.touches, kinds.contains("press") || kinds.contains("drag"),
                              !(node.isControl && !node.isGesture && node.disabled == true) else { continue }
                        node.steps.insert(zone(mark), at: index + 1)
                        space = (number, mark)
                    default: break
                    }
                }
                if let children = node.children {
                    node.children = draw(children, inside: marks, parent: space)
                } else if let (index, mark) = parent, space?.0 == index, node.disabled != true,
                          node.tap != nil || raw.marks.contains(where: { $0.touches?.contains("tap") == true }) {
                    node.steps.append(zone(mark, relativeTo: index))
                }
                return node
            }
        }
        return draw(nodes, inside: [], parent: nil)
    }

    func cancel(on root: ViewTree) -> Bool {
        guard var active = pointer else { return false }
        pointer = nil
        active.play.touches[0].cancelled = true
        active.play.touches[0].up = active.time.nextUp
        playRound(active.play, from: 0, listeners: active.listeners, on: root, after: active.time)
        #if VPHONE_EVENTUALLY
        if active.scrolls == true { root.panning?.end(speed: (0, 0), on: root) }
        #endif
        return true
    }

    #if VPHONE_EVENTUALLY
    /// Moves the scroll view around if no gesture took the finger by the time it left its place.
    private func scroll(_ active: inout Pointer, _ mark: TouchMark, _ x: Double, _ y: Double, at now: Double, in tree: [Node], on root: ViewTree) {
        guard let panning = root.panning, active.scrolls != false else { return }
        if active.scrolls == true {
            panning.move(active.slack.x - x, active.slack.y - y, isTotal: true, on: root)
            return
        }
        // The 10 points along the scroll are lost for good, as recorded on iOS 27.2.
        let distance = max(abs(x), abs(y))
        guard distance >= 10 else { return }
        let ranked = active.listeners.filter { $0.rank != .simultaneous }
        active.scrolls = false
        guard !(active.drags ? active.listeners : ranked).contains(where: { $0.hears(active.play, 0).success != nil }) else { return }
        let slack = (x: x * 10 / distance, y: y * 10 / distance)
        // The direction counts even if the finger has only just left.
        guard panning.drag(around: mark, -x, -y, in: tree, on: root) else { return }
        panning.move(slack.x - x, slack.y - y, isTotal: true, on: root)
        (active.scrolls, active.slack) = (true, slack)
        var play = active.play
        play.touches[0].cancelled = true
        play.touches[0].up = now.nextUp
        if !ranked.isEmpty { playRound(play, from: 0, listeners: ranked, on: root, after: active.time) }
        active.listeners.removeAll { $0.rank != .simultaneous }
    }
    #endif

    func update(_ step: [String], in tree: [Node], on root: ViewTree) -> String? {
        let event = step[2].split(separator: " ")
        guard event.count == 4, let x = Double(event[1]), let y = Double(event[2]), abs(x) <= 100_000, abs(y) <= 100_000,
              let ms = Double(event[3]), 0...3_600_000 ~= ms else { return "pointer takes a phase, x, y and elapsed milliseconds" }
        let phase = event[0]
        if phase == "begin" {
            guard ms == 0, let number = Int(step[1]), number > 0 else { return "pointer must start on a numbered view at time zero" }
            var index = 0
            var start: Pointer?
            _ = zones(tree) { target, mark in
                index += 1
                if index == number {
                    let play = Play(touches: [.init(down: 0, up: .infinity)], origin: (mark, x, y))
                    start = Pointer(target: step[1], listeners: listeners(play, target, on: root), play: play)
                    #if VPHONE_EVENTUALLY
                    start!.drags = target.node.marks.contains { $0.touches?.contains("drag") == true }
                    #endif
                }
            }
            guard let start else { return "No gesture at pointer target \(number)" }
            _ = cancel(on: root)
            pointer = start
        }
        guard var active = pointer, active.target == step[1], let origin = active.play.origin else { return "No pointer down on this view" }
        guard ["begin", "move", "end", "cancel"].contains(phase) else { return "Unknown pointer phase \(phase)" }
        if phase == "cancel" {
            _ = cancel(on: root)
            return nil
        }
        guard ms >= active.elapsed else { return "Pointer time went backwards" }
        let now = max(ms / 1000, active.time.nextUp)
        let (dx, dy) = (x - origin.x, y - origin.y)
        let last = active.play.touches[0].place(at: now)
        if dx != last.x || dy != last.y { active.play.touches[0].moves.append((now, dx, dy)) }
        if phase == "end" { active.play.touches[0].up = now.nextUp }
        #if VPHONE_EVENTUALLY
        scroll(&active, origin.mark, dx, dy, at: now, in: tree, on: root)
        #endif
        playRound(active.play, from: 0, listeners: active.listeners, on: root, after: active.time, through: phase == "end" ? .infinity : now)
        #if VPHONE_EVENTUALLY
        if phase == "end", active.scrolls == true {
            let touch = active.play.touches[0], before = touch.place(at: now - 0.1), after = touch.place(at: now), time = min(0.1, max(0.001, now))
            root.panning?.end(speed: ((before.x - after.x) / time, (before.y - after.y) / time), on: root)
        }
        #endif
        active.time = now
        active.elapsed = ms
        pointer = phase == "end" ? nil : active
        return nil
    }
}
