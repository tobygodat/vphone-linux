public struct RedactionReasons: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let placeholder = Self(rawValue: 1)
    public static let privacy = Self(rawValue: 2)
    public static let invalidated = Self(rawValue: 4)
}

extension EnvironmentValues {
    public var redactionReasons: RedactionReasons {
        get { self[.redaction, default: []] }
        set { self[.redaction, default: []] = newValue }
    }
}

extension View {
    /// Draws a plain bar for each text and symbol. As in Apple's accessibility, checks don't find what is behind it.
    /// `.privacy` and `.invalidated` only reach the environment.
    public func redacted(reason: RedactionReasons) -> some View {
        group.environment { $0.redactionReasons.formUnion(reason) }.modify { if reason.contains(.placeholder) { $0.redact(true) } }
    }
    public func unredacted() -> some View {
        group.environment { $0.redactionReasons = [] }.modify { $0.redact(false) }
    }
}

extension Node {
    /// The inner choice wins.
    fileprivate mutating func redact(_ flag: Bool) {
        ordered = true
        func mark(_ nodes: [Node]) -> [Node] {
            nodes.map { node in
                var node = node
                node.redact(flag)
                return node
            }
        }
        if children == nil { isRedacted = isRedacted ?? flag }
        children = children.map(mark)
        content = content.map(mark)
        parts = parts.map { $0.map(mark) }
        steps = steps.map { step in
            switch step {
            case .behind(let nodes, let alignment): .behind(mark(nodes), alignment)
            case .front(let nodes, let alignment): .front(mark(nodes), alignment)
            default: step
            }
        }
    }
}
