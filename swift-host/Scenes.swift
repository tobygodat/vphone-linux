import struct Foundation.CGSize
import FoundationEssentials

extension WindowGroup {
    public init(_ title: Text, id: String, @ViewBuilder content: () -> Group) { self.init(content: content) }
    public init(_ title: Text, @ViewBuilder content: () -> Group) { self.init(content: content) }
    @_disfavoredOverload public init(_ title: some StringProtocol, id: String, @ViewBuilder content: () -> Group) { self.init(content: content) }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: () -> Group) { self.init(content: content) }
    public init(id: String, @ViewBuilder content: () -> Group) { self.init(content: content) }
}

public struct WindowResizability: Sendable {
    public static let automatic = Self(), contentSize = Self(), contentMinSize = Self()
}

/// Windows on an iPhone fill the screen, and it has no menu bar.
extension Scene {
    public func defaultSize(_ size: CGSize) -> some Scene { self }
    public func defaultSize(width: Double, height: Double) -> some Scene { self }
    public func windowResizability(_ resizability: WindowResizability) -> some Scene { self }
    public func commands(@CommandsBuilder content: () -> some Commands) -> some Scene { self }
    public func commandsRemoved() -> some Scene { self }
    public func commandsReplaced(@CommandsBuilder content: () -> some Commands) -> some Scene { self }
}

/// Menus of a menu bar. The host never builds them.
@preconcurrency @MainActor public protocol Commands {
    associatedtype Body: Commands
    @CommandsBuilder var body: Body { get }
}
extension Never: Commands {}

public struct EmptyCommands: Commands {
    public nonisolated init() {}
    public var body: Never { fatalError() }
}

@preconcurrency @MainActor @resultBuilder public enum CommandsBuilder {
    public static func buildExpression<Content: Commands>(_ content: Content) -> Content { content }
    public static func buildBlock() -> EmptyCommands { EmptyCommands() }
    public static func buildBlock<Content: Commands>(_ content: Content) -> Content { content }
    public static func buildBlock<each Content: Commands>(_ content: repeat each Content) -> some Commands { EmptyCommands() }
    public static func buildIf(_ content: (some Commands)?) -> some Commands { EmptyCommands() }
    public static func buildEither(first: some Commands) -> EmptyCommands { EmptyCommands() }
    public static func buildEither(second: some Commands) -> EmptyCommands { EmptyCommands() }
    public static func buildLimitedAvailability(_ content: some Commands) -> some Commands { EmptyCommands() }
}

public struct CommandGroupPlacement: Sendable {
    public static let appInfo = Self(), appSettings = Self(), systemServices = Self(), appVisibility = Self(), appTermination = Self()
    public static let newItem = Self(), saveItem = Self(), importExport = Self(), printItem = Self()
    public static let undoRedo = Self(), pasteboard = Self(), textEditing = Self(), textFormatting = Self()
    public static let toolbar = Self(), sidebar = Self(), windowSize = Self(), windowList = Self(), singleWindowList = Self(), windowArrangement = Self()
    public static let help = Self()
}

public struct CommandGroup: Commands {
    public init(before group: CommandGroupPlacement, @ViewBuilder addition: () -> Group) {}
    public init(after group: CommandGroupPlacement, @ViewBuilder addition: () -> Group) {}
    public init(replacing group: CommandGroupPlacement, @ViewBuilder addition: () -> Group) {}
    public var body: EmptyCommands { EmptyCommands() }
}

public struct CommandMenu: Commands {
    public init(_ name: Text, @ViewBuilder content: () -> Group) {}
    @_disfavoredOverload public init(_ name: some StringProtocol, @ViewBuilder content: () -> Group) {}
    public var body: EmptyCommands { EmptyCommands() }
}

public struct SidebarCommands: Commands {
    public init() {}
    public var body: EmptyCommands { EmptyCommands() }
}
public struct ToolbarCommands: Commands {
    public init() {}
    public var body: EmptyCommands { EmptyCommands() }
}
public struct TextEditingCommands: Commands {
    public init() {}
    public var body: EmptyCommands { EmptyCommands() }
}
public struct TextFormattingCommands: Commands {
    public init() {}
    public var body: EmptyCommands { EmptyCommands() }
}
public struct InspectorCommands: Commands {
    public init() {}
    public var body: EmptyCommands { EmptyCommands() }
}

/// How a view answers the pointer of a mouse or trackpad over it. An iPhone shows no pointer.
public struct HoverEffect: Sendable {
    public static let automatic = Self(), highlight = Self(), lift = Self()
}

extension View {
    public func hoverEffect(_ effect: HoverEffect = .automatic) -> some View { self }
    public func hoverEffect(_ effect: HoverEffect = .automatic, isEnabled: Bool) -> some View { self }
    public func defaultHoverEffect(_ effect: HoverEffect?) -> some View { self }
    public func hoverEffectDisabled(_ disabled: Bool = true) -> some View { self }
}
