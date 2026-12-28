// Modifiers that only change how Xcode shows a preview. A running app looks the same with and without them, on iOS too.

public struct PreviewDevice: RawRepresentable, ExpressibleByStringLiteral, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
}

public struct InterfaceOrientation: Hashable, Identifiable, CaseIterable, Sendable {
    public let id: String
    public static let portrait = Self(id: "portrait"), portraitUpsideDown = Self(id: "portraitUpsideDown")
    public static let landscapeLeft = Self(id: "landscapeLeft"), landscapeRight = Self(id: "landscapeRight")
    public static var allCases: [Self] { [portrait, portraitUpsideDown, landscapeLeft, landscapeRight] }
}

extension View {
    public func previewDevice(_ device: PreviewDevice?) -> some View { self }
    public func previewDisplayName(_ name: String?) -> some View { self }
    public func previewInterfaceOrientation(_ orientation: InterfaceOrientation) -> some View { self }
}
