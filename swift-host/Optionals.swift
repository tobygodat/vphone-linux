/// A view that may be missing, such as `name.map(Text.init)`.
extension Optional: View, Primitive where Wrapped: View {
    public var body: Group { ViewBuilder.buildOptional(map { $0.group }) }
}

extension View {
    /// Without a font, the view keeps the one around it. iOS goes back to the body font instead.
    public func font(_ font: Font?) -> some View {
        font.map { self.font($0).group } ?? group
    }
}
