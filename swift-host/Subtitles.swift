extension View {
    /// Stands under the title of the screen. The first one counts, and that of a view inside goes before that of its container.
    public func navigationSubtitle(_ subtitle: Text) -> some View {
        let group = group
        return Group { tree in
            let before = tree.reports.bars.count, nodes = tree.render(beside: group)
            if tree.hasBars, !tree.reports.bars.dropFirst(before).contains(where: { $0.placement == .subtitle }) {
                tree.reports.bars.append(BarItem(placement: .subtitle, nodes: tree.render(subtitle.group, id: "subtitle")))
            }
            return nodes
        }
    }
    @_disfavoredOverload public func navigationSubtitle(_ subtitle: some StringProtocol) -> some View { navigationSubtitle(Text(String(subtitle))) }
}
