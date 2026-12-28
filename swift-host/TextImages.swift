extension Text {
    /// A symbol or picture that stands in a line like a letter.
    @_disfavoredOverload public init(_ image: Image) {
        self.init(verbatim: "")
        var run = Text(verbatim: "")
        run.picture = {
            guard case .ready(let nodes) = image.body.content, var node = nodes.first else { return Node(kind: "text", title: "") }
            node.stretch = nil
            node.steps = []
            return node
        }
        runs = [run]
    }
}
