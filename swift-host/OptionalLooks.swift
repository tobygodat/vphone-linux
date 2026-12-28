/// The form of this modifier that takes a value which may be missing. The other takes what most apps write, and compiles faster.
extension View {
    @_disfavoredOverload public func padding(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View {
        length.map { padding(edges, Double($0)).group } ?? padding(edges).group
    }
}
