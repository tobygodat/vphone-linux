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

public struct ScrollDismissesKeyboardMode: Equatable, Sendable {
    enum Way { case never, immediately, interactively }
    var way = Way.never
    /// As recorded in KeyboardScrolls, it keeps the keyboard.
    public static var automatic: Self { Self() }
    public static var immediately: Self { Self(way: .immediately) }
    public static var interactively: Self { Self(way: .interactively) }
    public static var never: Self { Self() }
}

@preconcurrency @MainActor public protocol TextSelectability { static var allowsSelection: Bool { get } }
public struct EnabledTextSelectability: TextSelectability { public static let allowsSelection = true }
public struct DisabledTextSelectability: TextSelectability { public static let allowsSelection = false }
extension TextSelectability where Self == EnabledTextSelectability { public static var enabled: Self { Self() } }
extension TextSelectability where Self == DisabledTextSelectability { public static var disabled: Self { Self() } }

extension View {
    /// Every `onSubmit` around a field runs, the innermost first. Nothing submits a search.
    public func onSubmit(of triggers: SubmitTriggers = .text, _ action: @escaping () -> Void) -> some View {
        modify { if triggers.contains(.text) { $0.addSubmit(action) } }
    }
    public func submitLabel(_ label: SubmitLabel) -> some View { self }
    public func autocorrectionDisabled(_ disable: Bool = true) -> some View { self }
    public func disableAutocorrection(_ disable: Bool?) -> some View { self }
    public func textInputAutocapitalization(_ mode: TextInputAutocapitalization?) -> some View {
        modify { if let mode { $0.autocapitalization = mode.type } }
    }
    /// Only builds where a finger can scroll read it.
    public func scrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardMode) -> some View {
        group.environment { $0[.dismissesKeyboard, default: .automatic] = mode }
    }
    /// Text that can be selected takes a long press for itself, as recorded in TextSelects. The innermost modifier counts.
    public func textSelection<Selectability: TextSelectability>(_ selectability: Selectability) -> some View {
        modify {
            let mark = PlaceMark()
            mark.selects = Selectability.allowsSelection
            $0.steps.append(.place(mark))
        }
    }

    /// Checks tap elements by name, so the shape of the area that can be tapped does not matter.
    public func contentShape(_ shape: some Shape, eoFill: Bool = false) -> some View { self }

    /// With `false`, checks find no control in the view.
    public func allowsHitTesting(_ enabled: Bool) -> some View {
        enabled ? group : modify {
            $0.changeAll { ($0.tap, $0.enter, $0.adjust, $0.turnPage) = (nil, nil, nil, nil) }
        }.touch(.blocks) { _Recognizer<Never>(steps: []) { _, _ in _Moments() } }
    }

    /// A long press would show the items, which checks can't do.
    public func contextMenu(@ViewBuilder menuItems: () -> Group) -> some View { self }
    public func contextMenu(@ViewBuilder menuItems: () -> Group, @ViewBuilder preview: () -> Group) -> some View { self }
}

extension Node {
    /// Changes this node and every node in, behind and in front of it.
    fileprivate mutating func changeAll(_ change: (inout Node) -> Void) {
        change(&self)
        func all(_ nodes: [Node]) -> [Node] {
            nodes.map { node in
                var node = node
                node.changeAll(change)
                return node
            }
        }
        children = children.map(all)
        steps = steps.map { step in
            switch step {
            case .behind(let nodes, let alignment): .behind(all(nodes), alignment)
            case .front(let nodes, let alignment): .front(all(nodes), alignment)
            default: step
            }
        }
    }

    fileprivate mutating func addSubmit(_ action: @escaping () -> Void) {
        changeAll { node in
            guard node.kind == "field" else { return }
            let inner = node.submit
            node.submit = {
                inner?()
                action()
            }
        }
    }
}
