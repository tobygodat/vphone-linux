/// What a view asks of the background of its bars.
struct BarLook {
    var paint: _Paint?
    var visibility: Visibility?
    var scheme: ColorScheme?

    /// The settings for one bar. Of two colors, the outer one was recorded to win. The others follow the same rule.
    static func of(_ bar: ToolbarPlacement, in items: [BarItem]) -> BarLook {
        var result = BarLook()
        for item in items where item.look?.bar == bar {
            guard let look = item.look?.look else { continue }
            result.paint = look.paint ?? result.paint
            result.visibility = look.visibility ?? result.visibility
            result.scheme = look.scheme ?? result.scheme
        }
        return result
    }

    /// As recorded, nothing changes unless the app makes the background visible: a color alone waits for content under the bar.
    /// Without a color, a color scheme only changes the title and the items.
    func apply(to row: inout Node) {
        guard visibility == .visible, paint != nil || scheme != nil else { return }
        if let paint { row.paint = paint.json }
        row.ordered = true
        if let scheme { row.order(.effect("[\"scheme\",\"\(scheme == .dark ? "dark" : "light")\"]")) }
    }
}

extension View {
    public func toolbarBackground(_ style: some ShapeStyle, for bars: ToolbarPlacement...) -> some View {
        look(BarLook(paint: style._paint), bars)
    }
    public func toolbarBackground(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        look(BarLook(visibility: visibility), bars)
    }
    public func toolbarBackgroundVisibility(_ visibility: Visibility, for bars: ToolbarPlacement...) -> some View {
        look(BarLook(visibility: visibility), bars)
    }
    /// Light or dark for the bar and what is in it, while its background is visible.
    public func toolbarColorScheme(_ scheme: ColorScheme?, for bars: ToolbarPlacement...) -> some View {
        look(BarLook(scheme: scheme), bars)
    }

    private func look(_ look: BarLook, _ bars: [ToolbarPlacement]) -> Group {
        let group = group
        return Group { tree in
            let nodes = tree.render(beside: group)
            for bar in bars.isEmpty ? [.automatic] : bars {
                let bar = bar == .automatic ? .navigationBar : bar
                tree.reports.bars.append(BarItem(placement: .background, nodes: [], look: (bar, look)))
            }
            return nodes
        }
    }
}
