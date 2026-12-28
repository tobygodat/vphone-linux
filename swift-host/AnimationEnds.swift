/// What to run once the next screen is built. On Apple this waits for the animation, even if it changes nothing.
enum AnimationEnds {
    private struct End {
        let action: () -> Void
        let due: Double
    }
    nonisolated(unsafe) private static var waiting: [End] = []

    /// `due` is in the virtual clock of Motion.swift, where there is one. The end that comes first runs first, also when nothing
    /// pumps. Core files name this type, so it names no animation.
    static func add(due: Double = 0, _ action: @escaping () -> Void) {
        waiting.insert(End(action: action, due: due), at: waiting.firstIndex { $0.due > due } ?? waiting.endIndex)
    }

    #if VPHONE_EVENTUALLY
    /// The time of the next end, if it comes before `limit`.
    static func next(until limit: Double) -> Double? { waiting.map(\.due).min().flatMap { $0 <= limit ? $0 : nil } }

    static var isEmpty: Bool { waiting.isEmpty }

    static func run(until time: Double) {
        let due = waiting.filter { $0.due <= time }
        waiting.removeAll { $0.due <= time }
        for end in due { end.action() }
    }
    #endif

    @MainActor static func nodes(of root: ViewTree) -> [Node] {
        var tree = root.nodes
        #if VPHONE_EVENTUALLY
        // The clock stands still, and `pump` runs them when it gets there.
        if Motion.current?.holds == true { return tree }
        #endif
        for _ in 0..<1000 {
            if waiting.isEmpty { return tree }
            let actions = waiting
            waiting = []
            for end in actions { end.action() }
            tree = root.nodes
        }
        waiting = []
        Host.unsupported = "The end of an animation starts another one each time, so the screen never settles."
        return tree
    }
}
