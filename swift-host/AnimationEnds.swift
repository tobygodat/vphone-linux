/// What to run once the next screen is built. On Apple this waits for the animation, even if it changes nothing.
enum AnimationEnds {
    nonisolated(unsafe) static var waiting: [() -> Void] = []

    @MainActor static func nodes(of root: ViewTree) -> [Node] {
        var tree = root.nodes
        for _ in 0..<1000 {
            if waiting.isEmpty { return tree }
            let actions = waiting
            waiting = []
            for action in actions { action() }
            tree = root.nodes
        }
        waiting = []
        Host.unsupported = "The end of an animation starts another one each time, so the screen never settles."
        return tree
    }
}
