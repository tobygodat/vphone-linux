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

/// The colors are an estimate.
public struct ButtonToggleStyle: ToggleStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.$isOn
        return Button { isOn.wrappedValue.toggle() } label: { configuration.label }.modify {
            ($0.style, $0.value, $0.ordered) = (isOn.wrappedValue ? .bordered : .borderless, isOn.wrappedValue ? "on" : "off", true)
        }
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
