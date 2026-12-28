/// The shape of a view for touches, given with `contentShape`.
final class SolidMark: PlaceMark {}

extension Toucher {
    private struct Area {
        let spot: TouchSpot
        let target: Target
    }

    /// In thirds of a point, the pixels of the screen, as the touches in TapReach and GestureForms land.
    private static func pixels(_ value: Double) -> Int { Int((value * 3 + 0.5 + 1e-6).rounded(.down)) }

    /// How far a touch is from the box, squared, or nil if it doesn't reach it. A finger reaches a view from 20 points away.
    private static func distance(_ x: Double, _ y: Double, _ box: Box) -> Int? {
        func gap(_ at: Double, _ start: Double, _ length: Double) -> Int? {
            let (at, start, end) = (pixels(at), pixels(start), pixels(start + length))
            return at < start - 60 || at >= end + 60 ? nil : max(start - at, at - end + 1, 0)
        }
        guard box.width > 0, box.height > 0, let across = gap(x, box.x, box.width), let down = gap(y, box.y, box.height) else { return nil }
        return across * across + down * down
    }

    private nonisolated static func hearsTap(_ target: Target) -> Bool {
        let node = target.node, marks = node.marks
        let isControl = node.isControl && !node.isGesture
        guard !isControl || node.disabled != true, !marks.contains(where: { $0.rank == .blocks }) else { return false }
        return node.kind == "button" && isControl && node.tap != nil || marks.contains { $0.touches?.contains("tap") == true }
    }

    /// Every part of the screen that hears a tap, the ones in front last, and where the view with the name is.
    private func areas(_ name: String, on root: ViewTree) -> (named: TouchSpot?, areas: [Area]) {
        var (areas, named): ([Area], TouchSpot?) = ([], nil)
        func look(_ nodes: [Node], inside outer: [LayoutStep], _ disabled: Bool) -> [Node] {
            nodes.map { raw in
                guard !raw.isHidden, raw.isRedacted != true else { return raw }
                var node = raw
                let disabled = disabled || raw.disabled == true, control = raw.labelSteps ?? 0
                func add(_ start: Int) -> TouchSpot {
                    let spot = TouchSpot()
                    var target = raw
                    target.steps = raw.steps[start...].filter(\.isPlace) + outer
                    (target.disabled, target.labelSteps) = (disabled, nil)
                    let found = Target(node: target, name: raw.identifier ?? raw.label ?? raw.title)
                    if Self.hearsTap(found) { areas.append(Area(spot: spot, target: found)) }
                    return spot
                }
                node.children = raw.children.map { look($0, inside: raw.steps.filter(\.isPlace) + outer, disabled) }
                for index in raw.steps.indices.reversed() {
                    let around = raw.steps[index...].filter(\.isPlace) + outer
                    var isSolid = false
                    switch raw.steps[index] {
                    case .behind(let nodes, let alignment):
                        node.steps[index] = .behind(look(nodes, inside: around, disabled), alignment)
                        isSolid = true
                    case .front(let nodes, let alignment): node.steps[index] = .front(look(nodes, inside: around, disabled), alignment)
                    case .fill: isSolid = true
                    case .place(let mark): isSolid = mark is SolidMark
                    default: break
                    }
                    if isSolid, !raw.isControl { node.steps.insert(.place(add(index)), at: index + 1) }
                }
                if raw.children == nil, raw.kind != "spacer" { node.steps.insert(.place(add(control)), at: control) }
                if named == nil, raw.identifier == name || raw.label == name || raw.title == name {
                    let spot = TouchSpot()
                    node.steps.insert(.place(spot), at: control)
                    named = spot
                }
                return node
            }
        }
        _ = Scenery(look(root.builtNodes, inside: [], false), finding: nil, tells: true)
        return (named, areas)
    }

    /// A view that hears taps inside the one that was hit takes a touch that lands beside it, as recorded in TapForms.
    private func inner(_ target: Target, _ areas: [Area], _ x: Double, _ y: Double) -> Target? {
        guard !target.node.isControl || target.node.isGesture, let hit = target.node.marks.first else { return nil }
        return areas.filter { area in
            let marks = area.target.node.marks
            return marks.contains { $0 === hit } && (area.target.node.isControl || marks.first !== hit)
        }.compactMap { area in Self.distance(x, y, area.spot.box).map { (area.target, $0) } }.min { $0.1 < $1.1 }?.0
    }

    /// The view inside that takes a tap on the middle of this one.
    func neighbor(_ target: Target, _ name: String, on root: ViewTree) -> Target? {
        guard !target.node.isControl || target.node.isGesture, !target.node.marks.isEmpty else { return nil }
        let (named, areas) = areas(name, on: root)
        guard let box = named?.box else { return nil }
        return inner(target, areas, box.x + box.width / 2, box.y + box.height / 2)
    }

    /// Touches the screen at a place counted from the middle of a view.
    func touch(_ step: [String], on root: ViewTree) -> String? {
        let numbers = step[2].split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
        guard numbers.count == 2, numbers.allSatisfy({ abs($0) <= 100_000 }) else {
            return "touch takes how far to the right and down of the middle, such as \"100 0\", not \(step[2].debugDescription)"
        }
        let (named, areas) = areas(step[1], on: root)
        guard let box = named?.box else { return "Expected a view named \(step[1].debugDescription) on the screen" }
        let x = box.x + box.width / 2 + numbers[0], y = box.y + box.height / 2 + numbers[1]
        let near = areas.compactMap { area in Self.distance(x, y, area.spot.box).map { (target: area.target, distance: $0) } }
        guard var target = near.last(where: { $0.distance == 0 })?.target ?? near.min(by: { $0.distance < $1.distance })?.target else { return nil }
        target = inner(target, areas, x, y) ?? target
        var play = Play(touches: [.init(down: 0, up: 0.05)])
        if let mark = target.node.marks.first {
            let box = TouchSpot.find(mark, nil, in: root).box
            play.origin = (mark, x - box.x, y - box.y)
        }
        playRound(play, from: 0, listeners: listeners(play, target, on: root), on: root)
        return nil
    }
}
