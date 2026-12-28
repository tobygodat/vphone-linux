// A file of its own, so that apps without a style for their text fields don't link it.

/// The label of a field that a style draws.
public struct _TextFieldStyleLabel: View, Primitive { public let body: Group }

@preconcurrency @MainActor public protocol TextFieldStyle {
    associatedtype _Body: View
    typealias _Label = _TextFieldStyleLabel
    @ViewBuilder func _body(configuration: TextField<_Label>) -> _Body
    /// Whether one of the system's styles has a border, and nil for an app's own style.
    var _hasBorder: Bool? { get }
}
extension TextFieldStyle { public var _hasBorder: Bool? { nil } }

public struct RoundedBorderTextFieldStyle: TextFieldStyle, Sendable {
    public nonisolated init() {}
    public func _body(configuration: TextField<_Label>) -> some View { configuration.textFieldStyle(self) }
    public var _hasBorder: Bool? { true }
}
public struct PlainTextFieldStyle: TextFieldStyle, Sendable {
    public nonisolated init() {}
    public func _body(configuration: TextField<_Label>) -> some View { configuration }
    public var _hasBorder: Bool? { false }
}
/// On an iPhone, a field without a style has no border.
public struct DefaultTextFieldStyle: TextFieldStyle, Sendable {
    public nonisolated init() {}
    public func _body(configuration: TextField<_Label>) -> some View { configuration }
    public var _hasBorder: Bool? { false }
}
extension TextFieldStyle where Self == RoundedBorderTextFieldStyle { public static var roundedBorder: Self { Self() } }
extension TextFieldStyle where Self == PlainTextFieldStyle { public static var plain: Self { Self() } }
extension TextFieldStyle where Self == DefaultTextFieldStyle { public static var automatic: Self { Self() } }

/// A style is a view of its own, so its @State and @FocusState belong to each field.
private struct Styled<Style: TextFieldStyle>: View {
    let style: Style
    let field: TextField<_TextFieldStyleLabel>
    var body: Group { style._body(configuration: field).group }
}

extension View {
    /// The style nearest to a field wins, and the field in a style's own body is a plain one.
    public func textFieldStyle<Style: TextFieldStyle>(_ style: Style) -> some View {
        guard let hasBorder = style._hasBorder else {
            let maker = FieldMaker { node in
                Styled(style: Inputs.fresh(style), field: TextField(node: node)).group.environment { $0.fieldMaker = nil }
            }
            return group.environment { $0.fieldMaker = maker }
        }
        return modify { $0.hasBorder = hasBorder ? true : nil }.environment { $0.fieldMaker = nil }
    }
}
