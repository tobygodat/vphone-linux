// A navigation screen that another one covers disappears, and appears again when it is uncovered.

/// A view that acts as it appears or disappears.
@MainActor
package protocol _VphoneAppearing: ViewNode {
    /// How many screens around the view are covered.
    var covered: Int { get set }
    func screenDidChange(hidden: Bool)
}

extension ViewNode {
    package func _vphoneCover(_ hidden: Bool) {
        for case let node as any _VphoneAppearing in descendants(where: { $0 is any _VphoneAppearing }) where node.isMounted && (hidden || node.covered > 0) {
            node.covered += hidden ? 1 : -1
            if node.covered == (hidden ? 1 : 0) { node.screenDidChange(hidden: hidden) }
        }
    }

    package func _vphoneIsInside(_ other: ViewNode) -> Bool {
        var node: ViewNode? = self
        while let current = node, current !== other { node = current.parent }
        return node != nil
    }
}
