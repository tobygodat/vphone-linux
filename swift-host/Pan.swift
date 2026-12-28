#if VPHONE_EVENTUALLY
import Foundation

/// Scrolls as a finger, wheel or trackpad does: `["pan", "2", "by 0 40 0 60"]` for a wheel that moved twice,
/// `["pan", "2", "to 0 90"]` for a finger that is 90 points from where it came down, and `["pan", "2", "end"]` when it lets
/// go, or `"end keyboard"` if that is over the keyboard. The number is that of the innermost scroll view there. Only builds for a page or with such a step hold this file.
@MainActor final class Panner: Panning {
    /// Whether the drawing tells a page the numbers.
    private static let isShown = getenv("VPHONE_PAGE") != nil
    /// How far a list is pulled down before it refreshes, without the 10 points a finger loses first. On iOS 27.2 a finger
    /// that moves 120 points does not refresh, and one that moves 140 does.
    private static let pull = 120.0
    /// The part of its speed, in points a second, that a scroll view still covers after the finger lifts.
    private static let glide = 0.499

    private struct Contact {
        let number: String
        /// The scroll views under the finger, the innermost first.
        let spots: [ScrollSpot]
        /// The one that moves, once the direction is known, and where it was.
        var spot: ScrollSpot?
        var start = (x: 0.0, y: 0.0)
        var over = 0.0
        /// Where on the screen the finger's height counts from. Only a keyboard needs it.
        var height = 0.0
        var hasRefreshed = false
    }
    private var contact: Contact?
    private var numbered: [ScrollSpot] = []

    static func watch(_ spot: ScrollSpot, in tree: ViewTree) {
        if tree.panning == nil { tree.panning = Panner() }
        spot.isFixed = !tree.environment.isScrollEnabled
        spot.refresh = tree.environment[.refreshes, default: nil]
        spot.dismisses = tree.environment[.dismissesKeyboard, default: ScrollDismissesKeyboardMode.automatic].way
    }

    /// Calls `found` for each scroll view of the screen in front, with those around it, the innermost first.
    private static func look(_ tree: [Node], _ found: ([ScrollSpot], Node) -> Void) {
        func look(_ nodes: [Node], _ outer: [ScrollSpot]) {
            for node in nodes where !node.isHidden {
                var spots = outer
                if let spot = node.spot, !spot.isFixed { spots.insert(spot, at: 0) }
                found(spots, node)
                for nodes in node.held { look(nodes, spots) }
            }
        }
        look(tree.first?.presentation == nil ? tree : tree[0].children ?? [], [])
    }

    private static func scrollers(_ tree: [Node]) -> [[ScrollSpot]] {
        var all: [[ScrollSpot]] = []
        look(tree) { spots, node in
            if let spot = node.spot, !spot.isFixed { all.append(spots) }
        }
        return all
    }

    func number(_ tree: [Node]) {
        guard Self.isShown else { return }
        for spot in numbered { spot.number = 0 }
        numbered = Self.scrollers(tree).map { $0[0] }
        for (index, spot) in numbered.enumerated() { spot.number = index + 1 }
    }

    func perform(_ step: [String], in tree: [Node], on root: ViewTree) -> String? {
        var words = step[2].split(separator: " ")
        let isLow = words.first == "end" && words.last == "keyboard"
        if isLow { words.removeLast() }
        let numbers = words.dropFirst().map { Double($0) ?? .nan }
        guard let kind = words.first, ["by", "to", "end"].contains(kind), numbers.allSatisfy({ abs($0) <= 100_000 }),
              kind == "end" ? [0, 2].contains(numbers.count) : !numbers.isEmpty && numbers.count % 2 == 0 else {
            return "pan takes \"by\" or \"to\" with distances right and down, or \"end\", not \(step[2].debugDescription)"
        }
        if kind == "end" {
            if isLow { lift(at: .infinity, on: root) }
            end(speed: numbers.isEmpty ? (0, 0) : (numbers[0], numbers[1]), on: root)
            return nil
        }
        if contact?.number != step[1] {
            let all = Self.scrollers(tree)
            guard let number = Int(step[1]), 1...max(1, all.count) ~= number, !all.isEmpty else {
                return "No scroll view \(step[1]): this screen has \(all.count)"
            }
            contact = Contact(number: step[1], spots: all[number - 1])
        }
        for index in stride(from: 0, to: numbers.count, by: 2) {
            if index > 0 { _ = Host.settled(root) }
            guard Host.unsupported == nil else { return nil }
            _ = move(numbers[index], numbers[index + 1], isTotal: kind == "to", on: root)
        }
        return nil
    }

    func drag(around mark: PlaceMark, _ x: Double, _ y: Double, in tree: [Node], on root: ViewTree) -> Bool {
        contact = nil
        Self.look(tree) { spots, node in
            guard contact == nil, !spots.isEmpty else { return }
            if node.steps.contains(where: { if case .place(let other) = $0 { other === mark } else { false } }) {
                contact = Contact(number: "", spots: spots)
            }
        }
        if root.focus != nil, let mark = mark as? TouchMark { contact?.height = TouchSpot.find(mark, nil, in: root).box.y }
        return contact != nil && move(x, y, isTotal: true, on: root)
    }

    /// Whether touches go through the view with this name.
    private static func passes(_ name: String, in tree: [Node]) -> Bool {
        let named = tree.flatMap { $0.leaves() }.filter { $0.identifier == name || $0.shows(name) }
        return !named.isEmpty && named.allSatisfy { $0.marks.contains { $0.rank == .blocks } }
    }

    func drag(_ step: [String], in tree: [Node], on root: ViewTree) -> String?? {
        contact = nil
        Self.look(tree) { spots, node in
            guard contact == nil, !spots.isEmpty, node.children == nil, node.identifier == step[1] || node.shows(step[1]) else { return }
            contact = Contact(number: "", spots: spots)
        }
        let isFree = contact == nil && Self.passes(step[1], in: tree)
        let place = isFree || root.focus != nil ? TouchSpot.find(nil, step[1], in: root).finger : nil
        if isFree, let place {
            // The view takes no touches, so the finger lands on what is behind it.
            let under = Scenery(root.builtNodes, finding: nil).front.filter { scroll in
                !scroll.spot.isFixed && scroll.box.x...(scroll.box.x + scroll.box.width) ~= place.x && scroll.box.y...(scroll.box.y + scroll.box.height) ~= place.y
            }
            if !under.isEmpty { contact = Contact(number: "", spots: under.reversed().map(\.spot)) }
        }
        guard contact != nil else { return nil }
        contact?.height = place?.y ?? 0
        let numbers = step[2].split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
        guard 2...3 ~= numbers.count, numbers.allSatisfy({ abs($0) <= 100_000 }), numbers.count == 2 || numbers[2] >= 0 else {
            contact = nil
            return "drag takes how far to the right and down, such as \"60 20\", not \(step[2].debugDescription)"
        }
        // The finger loses the first 10 points, and rests before it lifts.
        let distance = max(abs(numbers[0]), abs(numbers[1])), rest = distance > 10 ? 1 - 10 / distance : 0
        guard rest > 0 else {
            contact = nil
            return .some(nil)
        }
        for index in 1...9 {
            let part = -rest * Double(index) / 9
            guard Host.unsupported == nil else { break }
            guard move(numbers[0] * part, numbers[1] * part, isTotal: true, on: root) else {
                contact = nil
                return nil
            }
            _ = Host.settled(root)
        }
        lift(at: numbers[1], on: root)
        end(speed: (0, 0), on: root)
        return .some(nil)
    }

    /// Returns whether a scroll view takes the movement.
    @discardableResult func move(_ x: Double, _ y: Double, isTotal: Bool, on root: ViewTree) -> Bool {
        guard var contact else { return false }
        let isNew = root.windowing == nil, windows = Windows.of(root)
        if isNew {
            windows.look()
            _ = Host.settled(root)
        }
        if contact.spot == nil {
            guard x != 0 || y != 0 else { return false }
            let isAcross = abs(x) >= abs(y), way = isAcross ? x : y
            let able = contact.spots.compactMap(windows.box).filter { $0.axes.contains(isAcross ? .horizontal : .vertical) }
            let pulled = isAcross || way > 0 ? nil : able.first { $0.spot.refresh != nil }
            guard let box = able.first(where: { $0.hasRoom(way, isAcross: isAcross) }) ?? pulled ?? able.first else { return false }
            contact.spot = box.spot
            contact.start = (box.spot.x, box.spot.y)
            if box.spot.dismisses == .immediately { root.focus = nil }
        }
        guard let spot = contact.spot, let box = windows.box(spot) else { return false }
        if box.axes.contains(.horizontal) { spot.x = (isTotal ? contact.start.x : spot.x) + x }
        if box.axes.contains(.vertical) {
            spot.y = (isTotal ? contact.start.y : spot.y - contact.over) + y
            // A wheel that arrives at the top stops there. It pulls only if it began there.
            contact.over = spot.refresh != nil && (isTotal || contact.start.y == 0) ? max(0, -spot.y) : 0
        }
        _ = box.clampSpot(byHand: true)
        windows.look()
        if contact.over >= Self.pull, !contact.hasRefreshed {
            contact.hasRefreshed = true
            spot.refresh?.pull(root.tasks)
        }
        self.contact = contact
        return true
    }

    func lift(at y: Double, on root: ViewTree) {
        guard root.focus != nil, let contact, contact.spot?.dismisses == .interactively,
              let top = Scenery(root.builtNodes, finding: nil).keyboard, contact.height + y >= top else { return }
        root.focus = nil
    }

    /// Comes to rest where the view stops by itself.
    func end(speed: (x: Double, y: Double), on root: ViewTree) {
        guard let contact else { return }
        self.contact = nil
        guard let spot = contact.spot, let rules = spot.rules, let windows = root.windowing as? Windows, let box = windows.box(spot) else { return }
        let start = box.isVertical ? contact.start.y : contact.start.x, way = box.place - start
        box.shift(by: -way)
        rules.move(box, by: way + (box.isVertical ? speed.y : speed.x) * Self.glide, in: root)
        windows.look()
    }
}

private extension ScrollBox {
    func hasRoom(_ way: Double, isAcross: Bool) -> Bool {
        let (place, size) = isAcross ? (spot.x, content().width - box.width) : (spot.y, content().height - box.height)
        return way < 0 ? place > 0.5 : place < size - 0.5
    }
}
#endif
