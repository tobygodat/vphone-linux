/// Checks run the app and not its previews, so these only compile.
public struct PreviewDevice: RawRepresentable, ExpressibleByStringLiteral, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
}

public enum InterfaceOrientation: String, CaseIterable, Identifiable, Sendable {
    case portrait, portraitUpsideDown, landscapeLeft, landscapeRight
    public var id: String { rawValue }
}

extension View {
    public func previewDevice(_ value: PreviewDevice?) -> some View { self }
    public func previewDisplayName(_ value: String?) -> some View { self }
    public func previewInterfaceOrientation(_ value: InterfaceOrientation) -> some View { self }
}
