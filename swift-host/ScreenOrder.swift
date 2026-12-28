/// The order in which the views of each navigation screen go when another screen covers it, and when it comes back. That is
/// the order in which they first appeared, except for what came later.
@MainActor final class ScreenOrder: ScreenOrdering {
    private var screens: [[Identity]: [[Identity]]] = [:]
    /// The screens that stacks closed since the last actions ran, from the root up.
    private var closed: [[Identity]] = []

    static func of(_ tree: ViewTree) -> ScreenOrder {
        if let order = tree.screenOrder as? ScreenOrder { return order }
        let order = ScreenOrder()
        tree.screenOrder = order
        return order
    }

    func closes(_ screen: [Identity]) { if !closed.contains(screen) { closed.append(screen) } }

    /// Each closed screen goes on its own, with its tasks. Those below the top one go before others appear.
    func close(_ left: inout [Reporter], _ tasks: RunningTasks) -> (first: [() -> Void], last: [() -> Void], screens: Int) {
        var result: (first: [() -> Void], last: [() -> Void], screens: Int) = ([], [], 0)
        for (index, screen) in closed.enumerated() {
            let views = left.filter { $0.place.starts(with: screen) }
            if views.isEmpty { continue }
            left.removeAll { $0.place.starts(with: screen) }
            let actions = ViewTree.innerFirst(views.reversed()).compactMap(\.report.disappear)
            if actions.isEmpty { continue }
            let leaves: [() -> Void] = [{ tasks.cancel() }] + actions
            result.screens += 1
            screens = screens.filter { !$0.key.starts(with: screen) }
            if index < closed.count - 1 { result.first += leaves } else { result.last += leaves }
        }
        closed = []
        return result
    }

    private static func screen(_ place: [Identity]) -> [Identity]? {
        place.lastIndex { if case .screen = $0 { true } else { false } }.map { Array(place[...$0]) }
    }

    func note(_ views: [Reporter]) {
        var found: [[Identity]: [[Identity]]] = [:]
        for view in views { if let screen = Self.screen(view.place) { found[screen, default: []].append(view.place) } }
        for (screen, places) in found {
            guard let known = screens[screen] else {
                screens[screen] = places
                continue
            }
            if known.count == places.count, Set(known) == Set(places) { continue }
            screens[screen] = Self.merge(places, into: known)
        }
    }

    private static func merge(_ places: [[Identity]], into known: [[Identity]]) -> [[Identity]] {
        var result = known, old = Set(known), isSwitched = false
        for place in places where !old.contains(place) {
            old.insert(place)
            let last = place.lastIndex { if case .branch = $0 { true } else if case .item = $0 { true } else { false } }
            if let last, case .branch(let isTrue) = place[last],
               let index = result.firstIndex(where: { $0.starts(with: place[..<last] + [.branch(!isTrue)]) }) {
                // The other views of an `if` take the place of those they replace.
                result.insert(place, at: index)
                isSwitched = true
            } else if last != nil {
                // A new row follows the views around it.
                let around = result.lastIndex { place.starts(with: $0) }
                result.insert(place, at: around.map { $0 + 1 } ?? 0)
            } else {
                result.append(place)
            }
        }
        let now = Set(places)
        result.removeAll { !now.contains($0) }
        guard isSwitched, let first = places.firstIndex(where: { Reporter.choices($0) > 0 }) else { return result }
        // What follows the last `if` or `ForEach` of the screen goes last then.
        let after = Set(places[..<first].filter { place in !places[first...].contains { $0.starts(with: place) } })
        return result.filter { !after.contains($0) } + result.filter { after.contains($0) }
    }

    func sorted(_ views: [Reporter]) -> [Reporter] {
        var result = views
        for (screen, places) in screens {
            let indices = views.indices.filter { Self.screen(views[$0].place) == screen }
            if indices.count < 2 { continue }
            let ranks = Dictionary(places.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let ordered = indices.sorted { (ranks[views[$0].place] ?? .max, $0) < (ranks[views[$1].place] ?? .max, $1) }
            for (index, from) in zip(indices, ordered) { result[index] = views[from] }
        }
        return result
    }
}
