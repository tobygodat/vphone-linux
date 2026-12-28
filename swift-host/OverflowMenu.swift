extension ToolbarItemPlacement {
    /// Items for these stand in a menu called "More" with a glass of its own, right of the others, as recorded in ToolbarGroups.
    @MainActor public static var secondaryAction: Self {
        let placement = Self(slot: .trailing, name: "secondaryAction")
        BarStyling.secondary = placement
        BarStyling.overflow = { items in
            Menu { items } label: { Image(systemName: "ellipsis").accessibilityLabel("More") }.group
        }
        return placement
    }
}

/// The views of the "More" menu.
public struct ToolbarOverflowMenu: ToolbarContent {
    public let body: ToolbarItems
    public init(@ViewBuilder content: () -> Group) { body = ToolbarItem(placement: .secondaryAction, content: content).body }
}

public struct ToolbarItemVisibilityPriority: Hashable, Sendable {
    let level: Int
    public static let low = Self(level: -1), automatic = Self(level: 0), high = Self(level: 1)
}

extension ToolbarContent {
    /// Every item stays in the bar here, so none has to leave it first.
    public func visibilityPriority(_ priority: ToolbarItemVisibilityPriority) -> some ToolbarContent { self }
}
