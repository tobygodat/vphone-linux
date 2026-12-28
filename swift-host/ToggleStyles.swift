/// The parts of a toggle that a style arranges.
public struct ToggleStyleConfiguration {
    public struct Label: View, Primitive { public let body: Group }
    public let label: Label
    @Binding public var isOn: Bool
    /// Always false. Only a toggle over several values can be mixed.
    public let isMixed = false
}

@preconcurrency @MainActor public protocol ToggleStyle {
    associatedtype Body: View
    typealias Configuration = ToggleStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct DefaultToggleStyle: ToggleStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { Toggle(configuration) }
}

public struct SwitchToggleStyle: ToggleStyle {
    private let tint: Color?
    public nonisolated init() { tint = nil }
    public nonisolated init(tint: Color) { self.tint = tint }
    public func makeBody(configuration: Configuration) -> some View { Toggle(configuration).modify { if let tint { $0.tint = $0.tint ?? tint } } }
}

public struct ButtonToggleStyle: ToggleStyle {
    public nonisolated init() {}
    /// The size and colors are those of ToggleForms. The size is the same when it is off, with nothing behind the label.
    public func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.$isOn
        return Button { isOn.wrappedValue.toggle() } label: {
            configuration.label.padding(.horizontal, 12).padding(.vertical, 7).background(alignment: .center) {
                if isOn.wrappedValue { Capsule().fill(TintShapeStyle().opacity(0.18)) }
            }
        }.modify { $0.hold(isOn.wrappedValue ? "on" : "off") }
    }
}

extension ToggleStyle where Self == DefaultToggleStyle { public static var automatic: Self { Self() } }
extension ToggleStyle where Self == SwitchToggleStyle { public static var `switch`: Self { Self() } }
extension ToggleStyle where Self == ButtonToggleStyle { public static var button: Self { Self() } }

/// A style is a view of its own, so its @State and @Environment belong to each toggle.
private struct Styled<Style: ToggleStyle>: View {
    let style: Style
    let configuration: ToggleStyleConfiguration
    var body: Group { style.makeBody(configuration: configuration).group }
}

extension Toggle {
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, isOn: Binding<Bool>) {
        self.init(isOn: isOn) { Label(String(title), systemImage: systemImage) }
    }
    public init(_ configuration: ToggleStyleConfiguration) {
        self.init(isOn: configuration.$isOn) { configuration.label }
    }
}

extension View {
    public func toggleStyle<Style: ToggleStyle>(_ style: Style) -> some View {
        let maker = ToggleMaker { label, isOn in
            Styled(style: Inputs.fresh(style), configuration: ToggleStyleConfiguration(label: .init(body: label), isOn: isOn)).group
                .environment { $0.toggleMaker = nil }
        }
        // The style nearest to a toggle wins, and a style's own toggles are plain ones.
        return group.environment { $0.toggleMaker = maker }
    }
}
