/// What UIKit's appearance settings change in SwiftUI's bars. Only apps with such a setting link this file.
@_spi(Resources) @MainActor public struct BarStyles {
    public struct Title {
        public var color: Color?
        public var font: Font?
        public init(color: Color? = nil, font: Font? = nil) { (self.color, self.font) = (color, font) }

        func apply(to node: inout Node) {
            node.foreground = color ?? node.foreground
            if let font { (node.font, node.bold) = (font, nil) }
        }
    }

    public var background: Color?
    /// Whether a large title is behind the background, as it is since iOS 26 for every background but that of a bar that is not translucent.
    public var hidesLargeTitle = true
    public var title = Title(), largeTitle = Title()
    public var tabBackground: Color?, tabTint: Color?
    public init() {}

    /// Views show it from their next build on.
    public func use() {
        BarStyling.navigation = { column in
            guard var row = column.children?.first, let nodes = row.children else { return }
            if let index = nodes.firstIndex(where: { $0.kind == "text" && $0.slot == nil }) {
                (column.navigationBar == .inline ? title : largeTitle).apply(to: &row.children![index])
            }
            // A background from toolbarBackground goes first.
            if let background, row.paint == nil {
                row.paint = background._paint.json
                row.text.append(TextSetting(key: "coversTitle", value: "true"))
                if hidesLargeTitle, column.navigationBar != .inline, nodes.contains(where: { $0.kind == "text" && $0.slot == nil }) {
                    row.text.append(TextSetting(key: "hidesTitle", value: "true"))
                    SideEffects.ignore("the large title behind the background of UINavigationBar.appearance() (iOS 26 and later hide it too)")
                }
            }
            column.children![0] = row
            column.ordered = true
        }
        BarStyling.tabs = { row in
            if let tabBackground { row.paint = tabBackground._paint.json }
            row.tint = tabTint ?? row.tint
        }
    }
}
