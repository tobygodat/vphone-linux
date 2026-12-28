/// Shows the first of its views whose ideal size fits, or the last one. Measure.swift finds out which when it places the screen.
public struct ViewThatFits: View, Primitive {
    public let body: Group

    public init(in axes: Axis.Set = [.horizontal, .vertical], @FittingBuilder content: () -> [Group]) {
        let views = content()
        body = Group { tree in
            tree.settles()
            return tree.keep({ $0 ?? Fitting() }) { fitting in
                fitting.read()
                var built: [[Node]] = []
                let shown = views.enumerated().flatMap { index, view in
                    tree.hiding(unless: { index == fitting.chosen }) {
                        built.append(tree.render(view, at: .position(index)))
                        return built[index]
                    }
                }
                var node = Node(kind: "layers", children: shown, layerAlignment: .center, ordered: true)
                node.list = FittingNote(fitting, axes, built)
                return [node]
            }
        }
    }
}

/// Keeps the views apart, unlike `ViewBuilder`.
@preconcurrency @MainActor @resultBuilder public enum FittingBuilder {
    public static func buildExpression(_ view: some View) -> [Group] { [view.group] }
    public static func buildBlock(_ parts: [Group]...) -> [Group] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [Group]?) -> [Group] { (part ?? []).map { ViewBuilder.buildOptional($0) } }
    public static func buildEither(first: [Group]) -> [Group] { first.map { ViewBuilder.buildEither(first: $0) } }
    public static func buildEither(second: [Group]) -> [Group] { second.map { ViewBuilder.buildEither(second: $0) } }
    public static func buildLimitedAvailability(_ part: [Group]) -> [Group] { part }
}

/// Which view fits. nil until the screen was placed.
private final class Fitting: Source {
    var chosen: Int?
}

private final class FittingNote: Note, RowMeasuring {
    let fitting: Fitting, axes: Axis.Set, views: [[Node]]
    init(_ fitting: Fitting, _ axes: Axis.Set, _ views: [[Node]]) { (self.fitting, self.axes, self.views) = (fitting, axes, views) }
    func box(_ node: Node, _ face: Typeface, in measurer: Measurer) -> Sized {
        FittingBox(views.map { measurer.stack($0, face) }, axes, fitting)
    }
}

private final class FittingBox: Sized {
    let children: [Sized], axes: Axis.Set, fitting: Fitting
    init(_ children: [Sized], _ axes: Axis.Set, _ fitting: Fitting) {
        (self.children, self.axes, self.fitting) = (children, axes, fitting)
        super.init()
        if let child = children.last { (priority, ends) = (child.priority, child.ends) }
    }

    /// Only the axes that count ask for the ideal size.
    private func choice(_ width: Double?, _ height: Double?) -> Int? {
        let (across, down) = (axes.contains(.horizontal), axes.contains(.vertical))
        return children.firstIndex { child in
            let ideal = child.size(across ? nil : width, down ? nil : height)
            return !(across && ideal.width > (width ?? .infinity) + 0.001) && !(down && ideal.height > (height ?? .infinity) + 0.001)
        } ?? children.indices.last
    }

    override func measure(_ width: Double?, _ height: Double?) -> Size {
        choice(width, height).map { children[$0].size(width, height) } ?? Size(width: 0, height: 0)
    }
    override func baseline(_ width: Double?, _ height: Double?, last: Bool) -> Double? {
        choice(width, height).flatMap { children[$0].baseline(width, height, last: last) }
    }
    override func place(_ x: Double, _ y: Double, _ width: Double?, _ height: Double?, in scene: Scenery) {
        let choice = choice(width, height)
        if scene.tells, fitting.chosen != choice {
            fitting.chosen = choice
            fitting.changed()
            scene.hasMoved = true
        }
        if let choice { children[choice].put(x, y, width, height, in: scene) }
    }
}
