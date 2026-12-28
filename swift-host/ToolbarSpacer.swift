public struct SpacerSizing: Equatable, Sendable {
    let isFixed: Bool
    public static let fixed = Self(isFixed: true), flexible = Self(isFixed: false)
}

/// Parts the glass of the items beside it, as recorded in ToolbarPlaces. In a bottom bar, a flexible one takes the free room.
public struct ToolbarSpacer: ToolbarContent {
    public let body: ToolbarItems
    public init(_ sizing: SpacerSizing = .flexible, placement: ToolbarItemPlacement = .automatic) {
        var node = Node(kind: "spacer")
        node.setText("isApart", "true")
        if sizing.isFixed { (node.gap, node.isSpaced) = (12, true) }
        body = ToolbarItems(items: [.init(placement: placement, content: Group([node]))])
    }
}
