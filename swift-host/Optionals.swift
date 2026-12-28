/// A view that may be missing, such as `name.map(Text.init)`.
extension Optional: View, Primitive where Wrapped: View {
    public var body: Group { ViewBuilder.buildOptional(map { $0.group }) }
}
