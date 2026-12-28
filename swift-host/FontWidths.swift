/// The fonts that the host draws with have one width and no small capitals, so these change nothing on the screen.
extension Font {
    public struct Width: Hashable, Sendable {
        private let name: String
        public static let compressed = Self(name: "compressed"), condensed = Self(name: "condensed")
        public static let standard = Self(name: "standard"), expanded = Self(name: "expanded")
    }
    public func width(_ width: Width) -> Font { self }
    public func smallCaps() -> Font { self }
    public func lowercaseSmallCaps() -> Font { self }
    public func uppercaseSmallCaps() -> Font { self }
}

extension Text {
    public func fontWidth(_ width: Font.Width?) -> Text { self }
}

extension View {
    public func fontWidth(_ width: Font.Width?) -> some View { self }
}
