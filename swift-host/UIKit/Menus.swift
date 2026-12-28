import Foundation

/// The host has no menu bar and no hardware keyboard, so it never calls `buildMenu`, reads `keyCommands` or sends a command.
@preconcurrency @MainActor open class UIMenuElement: NSObject {
    public struct State: RawRepresentable, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let off = Self(rawValue: 0), on = Self(rawValue: 1), mixed = Self(rawValue: 2)
    }
    public struct Attributes: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let disabled = Self(rawValue: 1), destructive = Self(rawValue: 2), hidden = Self(rawValue: 4), keepsMenuPresented = Self(rawValue: 8)
    }

    fileprivate var words: String
    fileprivate var picture: UIImage?
    init(_ title: String, _ image: UIImage?) { (words, picture) = (title, image) }
    public var title: String { words }
    public var image: UIImage? { picture }
}

@preconcurrency @MainActor open class UICommand: UIMenuElement {
    public let action: Selector
    public let propertyList: Any?
    open var discoverabilityTitle: String?
    open var attributes: Attributes
    open var state: State
    public override var title: String { get { words } set { words = newValue } }
    public override var image: UIImage? { get { picture } set { picture = newValue } }

    public init(
        title: String = "", image: UIImage? = nil, action: Selector, propertyList: Any? = nil,
        discoverabilityTitle: String? = nil, attributes: Attributes = [], state: State = .off
    ) {
        (self.action, self.propertyList, self.discoverabilityTitle, self.attributes, self.state) = (action, propertyList, discoverabilityTitle, attributes, state)
        super.init(title, image)
    }
}

public struct UIKeyModifierFlags: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let alphaShift = Self(rawValue: 1 << 16), shift = Self(rawValue: 1 << 17), control = Self(rawValue: 1 << 18)
    public static let alternate = Self(rawValue: 1 << 19), command = Self(rawValue: 1 << 20), numericPad = Self(rawValue: 1 << 21)
}

@preconcurrency @MainActor open class UIKeyCommand: UICommand {
    public nonisolated static let inputUpArrow = "UIKeyInputUpArrow", inputDownArrow = "UIKeyInputDownArrow"
    public nonisolated static let inputLeftArrow = "UIKeyInputLeftArrow", inputRightArrow = "UIKeyInputRightArrow"
    public nonisolated static let inputEscape = "UIKeyInputEscape", inputDelete = "UIKeyInputDelete"
    public nonisolated static let inputPageUp = "UIKeyInputPageUp", inputPageDown = "UIKeyInputPageDown"
    public nonisolated static let inputHome = "UIKeyInputHome", inputEnd = "UIKeyInputEnd"

    public let input: String?
    public let modifierFlags: UIKeyModifierFlags
    open var wantsPriorityOverSystemBehavior = false

    public init(
        title: String = "", image: UIImage? = nil, action: Selector, input: String, modifierFlags: UIKeyModifierFlags = [],
        propertyList: Any? = nil, discoverabilityTitle: String? = nil, attributes: Attributes = [], state: State = .off
    ) {
        (self.input, self.modifierFlags) = (input, modifierFlags)
        super.init(
            title: title, image: image, action: action, propertyList: propertyList,
            discoverabilityTitle: discoverabilityTitle, attributes: attributes, state: state)
    }
    public convenience init(input: String, modifierFlags: UIKeyModifierFlags, action: Selector) {
        self.init(action: action, input: input, modifierFlags: modifierFlags)
    }
}

@preconcurrency @MainActor open class UIMenu: UIMenuElement {
    public struct Identifier: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public init(rawValue: String) { self.rawValue = rawValue }
        private static func apple(_ name: String) -> Self { Self("com.apple.menu." + name) }
        public static let root = apple("root"), application = apple("application"), file = apple("file"), edit = apple("edit")
        public static let format = apple("format"), view = apple("view"), window = apple("window"), help = apple("help")
        public static let about = apple("about"), preferences = apple("preferences"), services = apple("services"), quit = apple("quit")
        public static let undoRedo = apple("undo-redo"), standardEdit = apple("standard-edit"), find = apple("find")
        public static let font = apple("font"), textSize = apple("text-size"), toolbar = apple("toolbar"), fullscreen = apple("fullscreen")
    }
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let displayInline = Self(rawValue: 1), destructive = Self(rawValue: 2), singleSelection = Self(rawValue: 32)
    }

    public let identifier: Identifier
    public let options: Options
    public let children: [UIMenuElement]
    public init(title: String = "", image: UIImage? = nil, identifier: Identifier? = nil, options: Options = [], children: [UIMenuElement] = []) {
        (self.identifier, self.options, self.children) = (identifier ?? Identifier("dynamic." + UUID().uuidString), options, children)
        super.init(title, image)
    }
    open func replacingChildren(_ children: [UIMenuElement]) -> UIMenu {
        UIMenu(title: title, image: image, identifier: identifier, options: options, children: children)
    }
}

@preconcurrency @MainActor public protocol UIMenuBuilder: AnyObject {
    func menu(for identifier: UIMenu.Identifier) -> UIMenu?
    func replace(menu identifier: UIMenu.Identifier, with menu: UIMenu)
    func replaceChildren(ofMenu identifier: UIMenu.Identifier, from children: ([UIMenuElement]) -> [UIMenuElement])
    func insertSibling(_ menu: UIMenu, beforeMenu identifier: UIMenu.Identifier)
    func insertSibling(_ menu: UIMenu, afterMenu identifier: UIMenu.Identifier)
    func insertChild(_ menu: UIMenu, atStartOfMenu identifier: UIMenu.Identifier)
    func insertChild(_ menu: UIMenu, atEndOfMenu identifier: UIMenu.Identifier)
    func remove(menu identifier: UIMenu.Identifier)
}
