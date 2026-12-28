// A file of its own, so that apps without a style for their text fields don't link it.

public protocol TextFieldStyle { var _hasBorder: Bool { get } }
public struct RoundedBorderTextFieldStyle: TextFieldStyle, Sendable {
    public init() {}
    public var _hasBorder: Bool { true }
}
public struct PlainTextFieldStyle: TextFieldStyle, Sendable {
    public init() {}
    public var _hasBorder: Bool { false }
}
/// On an iPhone, a field without a style has no border.
public struct DefaultTextFieldStyle: TextFieldStyle, Sendable {
    public init() {}
    public var _hasBorder: Bool { false }
}
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle { public static var roundedBorder: Self { Self() } }
extension TextFieldStyle where Self == PlainTextFieldStyle { public static var plain: Self { Self() } }
extension TextFieldStyle where Self == DefaultTextFieldStyle { public static var automatic: Self { Self() } }

extension View {
    public func textFieldStyle(_ style: some TextFieldStyle) -> some View {
        modify { $0.textFieldStyle = style._hasBorder ? RoundedBorderTextFieldStyle() : nil }
    }
}
