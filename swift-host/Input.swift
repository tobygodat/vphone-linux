// Modifiers about typing and touching that change nothing on the screens a check sees.

public struct SubmitTriggers: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let text = SubmitTriggers(rawValue: 1)
    public static let search = SubmitTriggers(rawValue: 2)
}

public struct SubmitLabel: Sendable {
    public static let done = Self(), go = Self(), send = Self(), join = Self(), route = Self()
    public static let search = Self(), `return` = Self(), next = Self(), `continue` = Self()
}

public struct TextInputAutocapitalization: Sendable {
    let type: UITextAutocapitalizationType
    public static var never: Self { Self(type: .none) }
    public static var words: Self { Self(type: .words) }
    public static var sentences: Self { Self(type: .sentences) }
    public static var characters: Self { Self(type: .allCharacters) }
}

public struct ScrollDismissesKeyboardMode: Sendable {
    public static var automatic: Self { Self() }
    public static var immediately: Self { Self() }
    public static var interactively: Self { Self() }
    public static var never: Self { Self() }
}

@preconcurrency @MainActor public protocol TextSelectability { static var allowsSelection: Bool { get } }
public struct EnabledTextSelectability: TextSelectability { public static let allowsSelection = true }
public struct DisabledTextSelectability: TextSelectability { public static let allowsSelection = false }
extension TextSelectability where Self == EnabledTextSelectability { public static var enabled: Self { Self() } }
extension TextSelectability where Self == DisabledTextSelectability { public static var disabled: Self { Self() } }

extension View {
    /// Never runs: a check types text but does not press Return.
    public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View { self }
    public func submitLabel(_ label: SubmitLabel) -> some View { self }
    public func autocorrectionDisabled(_ disable: Bool = true) -> some View { self }
    public func disableAutocorrection(_ disable: Bool?) -> some View { self }
    public func textInputAutocapitalization(_ mode: TextInputAutocapitalization?) -> some View {
        modify { if let mode { $0.autocapitalization = mode.type } }
    }
    public func scrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardMode) -> some View { self }
    public func textSelection(_ selectability: some TextSelectability) -> some View { self }

    /// Checks tap elements by name, so the shape of the area that can be tapped does not matter.
    public func contentShape(_ shape: some Shape, eoFill: Bool = false) -> some View { self }

    /// With `false`, checks find no control in the view.
    public func allowsHitTesting(_ enabled: Bool) -> some View {
        modify { if !enabled { $0.ignoreTaps() } }
    }

    /// A long press would show the items, which checks can't do.
    public func contextMenu(@ViewBuilder menuItems: () -> Group) -> some View { self }
    public func contextMenu(@ViewBuilder menuItems: () -> Group, @ViewBuilder preview: () -> Group) -> some View { self }
}

extension Node {
    fileprivate mutating func ignoreTaps() {
        (tap, enter) = (nil, nil)
        func quiet(_ nodes: [Node]) -> [Node] {
            nodes.map { node in
                var node = node
                node.ignoreTaps()
                return node
            }
        }
        children = children.map(quiet)
        steps = steps.map { step in
            switch step {
            case .behind(let nodes, let alignment): .behind(quiet(nodes), alignment)
            case .front(let nodes, let alignment): .front(quiet(nodes), alignment)
            default: step
            }
        }
    }
}
