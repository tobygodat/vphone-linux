/// The forms of these modifiers that take a value which may be missing. The others take what most apps write, and compile faster.
extension View {
    @_disfavoredOverload public func font(_ font: Font?) -> some View { font.map { self.font($0).group } ?? group }
    @_disfavoredOverload public func padding(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View {
        length.map { padding(edges, Double($0)).group } ?? padding(edges).group
    }
}
