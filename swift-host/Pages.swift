/// The pages of a `TabView` in the page style. A page appears after the views around it have changed, and one that a swipe
/// brings appears before the selection changes.
@MainActor final class Pages {
    private unowned let state: TabState
    /// The pages that have appeared and not disappeared since.
    private(set) var appeared: Set<Int> = []
    private var next: Int?
    /// Whether a page has a symbol in its `.tabItem`. iOS shows it in place of the dot, which makes the row of dots higher.
    var hasSymbols = false

    private init(_ state: TabState) { self.state = state }

    static func of(_ state: TabState, _ tree: ViewTree) -> Pages? {
        guard tree.environment[.tabViewStyle, default: ""] == "page" else { return nil }
        return state.pages ?? Pages(state)
    }

    /// Turns the column of pages into the page on show with its dots. Returns what continues a change of page.
    func finish(_ column: inout Node, in tree: ViewTree) -> [Node] {
        let count = state.tabs.count, shown = state.shown
        column.turnPage = Self.turner { [unowned self] step in
            guard state.tabs.indices.contains(state.shown + step) else { return }
            next = state.shown + step
            appear(state.shown + step)
        }
        let look: String = tree.environment[.pageDots, default: "automatic"]
        if look != "never", count > 1 || look == "always" && count > 0 {
            var dots = Node(kind: "dots", value: "\(shown + 1) of \(count)", label: "page dots")
            dots.isProminent = tree.environment[.pageBackground, default: false]
            dots.isSymbol = hasSymbols
            column.children!.append(dots)
        }
        guard state.found, let action = action(shown) else { return [] }
        return tree.render(beside: Group { tree in
            tree.report { [] } as: { Report(appear: action, update: { _ in action }) }
        })
    }

    /// Turns a page by a step. iOS stays when a finger moves 30 points and turns after 190. What it does between is a guess.
    static func turner(_ turn: @escaping (Int) -> Void) -> ([String]) -> String?? {
        { step in
            if step[0] == "swipe" {
                turn(step[2] == "left" ? 1 : -1)
                return .some(nil)
            }
            guard step[0] == "drag" else { return nil }
            let numbers = step[2].split(separator: " ", omittingEmptySubsequences: false).map { Double($0) ?? .nan }
            guard 2...3 ~= numbers.count, numbers.allSatisfy({ abs($0) <= 100_000 }), numbers.count == 2 || numbers[2] >= 0 else {
                return "drag takes how far to the right and down, such as \"60 20\", not \(step[2].debugDescription)"
            }
            if abs(numbers[0]) >= 100, abs(numbers[0]) > abs(numbers[1]) { turn(numbers[0] < 0 ? 1 : -1) }
            return .some(nil)
        }
    }

    private func action(_ shown: Int) -> (() -> Void)? {
        if let next {
            return {
                self.next = nil
                self.appeared.remove(shown)
                self.state.select(next, self.state.tabs[next].tag)
            }
        }
        guard !appeared.contains(shown) else { return nil }
        guard !appeared.isEmpty else { return { self.appear(shown) } }
        return {
            self.appeared = []
            self.state.changed()
        }
    }

    private func appear(_ index: Int) {
        appeared.insert(index)
        state.visited.insert(index)
        state.changed()
    }
}

public protocol TabViewStyle: Sendable {
    var _name: String { get }
    var _dots: String? { get }
}
extension TabViewStyle { public var _dots: String? { nil } }
public struct DefaultTabViewStyle: TabViewStyle { public init() {}; public var _name: String { "automatic" } }
public struct TabBarOnlyTabViewStyle: TabViewStyle { public init() {}; public var _name: String { "automatic" } }
public struct SidebarAdaptableTabViewStyle: TabViewStyle { public init() {}; public var _name: String { "automatic" } }
public struct PageTabViewStyle: TabViewStyle {
    public struct IndexDisplayMode: Sendable {
        fileprivate let name: String
        public static let automatic = Self(name: "automatic")
        public static let always = Self(name: "always")
        public static let never = Self(name: "never")
    }

    private let mode: IndexDisplayMode
    public init(indexDisplayMode: IndexDisplayMode = .automatic) { mode = indexDisplayMode }
    public var _name: String { "page" }
    public var _dots: String? { mode.name }
}

extension TabViewStyle where Self == DefaultTabViewStyle { public static var automatic: Self { Self() } }
extension TabViewStyle where Self == TabBarOnlyTabViewStyle { public static var tabBarOnly: Self { Self() } }
extension TabViewStyle where Self == SidebarAdaptableTabViewStyle { public static var sidebarAdaptable: Self { Self() } }
extension TabViewStyle where Self == PageTabViewStyle {
    public static var page: Self { Self() }
    public static func page(indexDisplayMode: PageTabViewStyle.IndexDisplayMode) -> Self { Self(indexDisplayMode: indexDisplayMode) }
}

public protocol IndexViewStyle: Sendable { var _hasBackground: Bool { get } }
public struct PageIndexViewStyle: IndexViewStyle {
    public struct BackgroundDisplayMode: Sendable {
        fileprivate let isShown: Bool
        public static let automatic = Self(isShown: false)
        public static let interactive = Self(isShown: false)
        public static let always = Self(isShown: true)
        public static let never = Self(isShown: false)
    }

    private let mode: BackgroundDisplayMode
    public init(backgroundDisplayMode: BackgroundDisplayMode = .automatic) { mode = backgroundDisplayMode }
    public var _hasBackground: Bool { mode.isShown }
}

extension IndexViewStyle where Self == PageIndexViewStyle {
    public static var page: Self { Self() }
    public static func page(backgroundDisplayMode: PageIndexViewStyle.BackgroundDisplayMode) -> Self {
        Self(backgroundDisplayMode: backgroundDisplayMode)
    }
}

extension View {
    public func tabViewStyle(_ style: some TabViewStyle) -> some View {
        let (name, dots) = (style._name, style._dots)
        return group.environment {
            $0[.tabViewStyle, default: name] = name
            if let dots { $0[.pageDots, default: dots] = dots }
        }
    }
    public func indexViewStyle(_ style: some IndexViewStyle) -> some View {
        let isShown = style._hasBackground
        return group.environment { $0[.pageBackground, default: isShown] = isShown }
    }
}

extension View {
    /// The pages of a `TabView`, turned by UIKit instead.
    @_spi(Resources) public func turned(dots: (count: Int, index: Int)?, by turn: @escaping (Int) -> Void) -> some View {
        tabViewStyle(.page(indexDisplayMode: .never)).modify { node in
            node.turnPage = Pages.turner(turn)
            guard let dots else { return }
            node.children?.append(Node(kind: "dots", value: "\(dots.index + 1) of \(dots.count)", label: "page dots"))
        }
    }
}
