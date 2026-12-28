// Every app links this file, because Node and ViewTree name these types. Presentation.swift, Alerts.swift, Bars.swift and
// Tabs.swift hold the rest, which only apps that use it need.

/// A screen shown over another one. The host keeps what is behind it only for the drawing.
final class Presentation {
    enum Style: String { case sheet, cover, alert, dialog, menu, popover }

    let style: Style
    /// Screens that views of this one show in turn.
    let next: [Node]
    /// What a swipe or a tap outside does. Nil if the app turned that off.
    let dismiss: (@MainActor () -> Void)?
    var backdrop: [Node] = []
    /// Light or dark, if this screen asks for another one than the window has.
    var scheme: ColorScheme?

    init(style: Style, next: [Node], dismiss: (@MainActor () -> Void)?) {
        self.style = style
        self.next = next
        self.dismiss = dismiss
    }

    /// Puts each presented screen over the one that shows it.
    static func stack(_ nodes: [Node], _ presented: [Node]) -> [Node] {
        guard let top = presented.first, let presentation = top.presentation else { return nodes }
        presentation.backdrop = nodes
        return stack([top], presentation.next)
    }
}

/// What a sheet's content asks of the sheet.
struct SheetOptions {
    var detent: PresentationDetent?
    var background: Color?
    var cornerRadius: Double?
    var showsIndicator: Bool?
    var isResizable = false
    var staysOpen = false
    /// What a popover becomes on an iPhone, if its content says so. A sheet can only become a cover.
    var adaptation: Presentation.Style?
    /// What the Cancel button of a dialog does. iOS doesn't show that button and runs it for a tap outside.
    var cancel: (() -> Void)?
}

/// One place that can show a screen, and who is showing one over it.
final class PresentationSlot: Source {
    var id: AnyHashable?
    let scope = ScreenScope()
    weak var showing: PresentationSlot?
    var scheme: ColorScheme?
    /// Set once a view on this screen uses `preferredColorScheme`.
    var wantedScheme: ((ViewTree) -> ColorScheme?)?
}

public struct PresentationDetent: Hashable, Sendable {
    /// With the 34 points below the safe area, on an iPhone 17 Pro.
    let height: Double
    private static let full = 812.0

    public static let large = PresentationDetent(height: full)
    public static let medium = PresentationDetent(height: 469.67)
    public static func height(_ height: Double) -> PresentationDetent { PresentationDetent(height: min(max(height, 0) + 34, full)) }
    public static func fraction(_ fraction: Double) -> PresentationDetent { PresentationDetent(height: 34 + (full - 34) * min(max(fraction, 0), 1)) }
}

public struct ButtonRole: Equatable, Sendable {
    let name: String
    public static let destructive = ButtonRole(name: "destructive")
    public static let cancel = ButtonRole(name: "cancel")
    public static let confirm = ButtonRole(name: "confirm")
    public static let close = ButtonRole(name: "close")
}

/// Where an item goes in the bars of a navigation screen.
public struct ToolbarItemPlacement: Equatable, Sendable {
    enum Slot: String { case leading, title, subtitle, trailing, bottom, keyboard, search, lowSearch, background }
    let slot: Slot
    let name: String
    var isSecondary: Bool { name == "secondaryAction" }

    public static let automatic = Self(slot: .trailing, name: "automatic")
    public static let principal = Self(slot: .title, name: "principal")
    public static let navigation = Self(slot: .leading, name: "navigation")
    public static let topBarLeading = Self(slot: .leading, name: "topBarLeading")
    public static let topBarTrailing = Self(slot: .trailing, name: "topBarTrailing")
    public static let topBarPinnedTrailing = Self(slot: .trailing, name: "topBarPinnedTrailing")
    public static let navigationBarLeading = topBarLeading
    public static let navigationBarTrailing = topBarTrailing
    public static let primaryAction = Self(slot: .trailing, name: "primaryAction")
    public static let confirmationAction = Self(slot: .trailing, name: "confirmationAction")
    public static let cancellationAction = Self(slot: .leading, name: "cancellationAction")
    public static let destructiveAction = Self(slot: .trailing, name: "destructiveAction")
    static let search = Self(slot: .search, name: "search")
    static let subtitle = Self(slot: .subtitle, name: "subtitle")
    static let lowSearch = Self(slot: .lowSearch, name: "lowSearch")
    static let background = Self(slot: .background, name: "background")
    public static let bottomBar = Self(slot: .bottom, name: "bottomBar")
    public static let status = Self(slot: .bottom, name: "status")
    /// On show while a field has the focus.
    public static let keyboard = Self(slot: .keyboard, name: "keyboard")
}

/// Bars whose visibility an app can change.
public struct ToolbarPlacement: Hashable, Sendable {
    let name: String
    public static let automatic = Self(name: "automatic")
    public static let navigationBar = Self(name: "navigationBar")
    public static let tabBar = Self(name: "tabBar")
    public static let bottomBar = Self(name: "bottomBar")
    static let backButton = Self(name: "backButton")
}

/// What a view put in the bars of its navigation screen.
struct BarItem {
    let placement: ToolbarItemPlacement
    let nodes: [Node]
    /// Whether no bar shows it. A failing check then says why.
    var isLost = false
    /// Whether it comes from a stack inside the one with the bar. Those stand after the others.
    var isInner = false
    /// Lays out a screen with a search field, with the other items and the usual layout given to it. So other apps don't link the code.
    var search: (@MainActor ([Node], [BarItem], ([BarItem]) -> Node) -> Node)?
    /// The background of a bar, instead of nodes. BarFills.swift sets it, so that only apps with one link that file.
    var fill: BarFilling?
}

/// Something that colors the row of a bar.
@MainActor protocol BarFilling {
    func apply(_ bar: ToolbarPlacement, in items: [BarItem], to row: inout Node)
}

/// The step that drags one view onto another. Drops.swift sets it, so that only apps with such views link that file.
@MainActor enum DropStep { static var perform: (([String], [Node], ViewTree) -> String?)? }

/// What changes the look of every bar. BarStyles.swift sets it, so that only apps with such a setting link that file.
@MainActor enum BarStyling {
    static var navigation: ((inout Node) -> Void)?, tabs: ((inout Node) -> Void)?
    /// The menu for secondary items. OverflowMenu.swift sets it.
    static var overflow: ((Group) -> Group)?
}

extension Node {
    /// Whether this view or one inside it hides the bar.
    func hides(_ bar: ToolbarPlacement) -> Bool {
        hiddenBars.contains(bar) || (children ?? []).contains { $0.hides(bar) }
    }

    /// A bar's items. Those on one side share a background, except a confirming one, which has its own color.
    static func bar(_ items: [BarItem], _ slots: [ToolbarItemPlacement.Slot]) -> [Node] {
        var result: [Node] = []
        for slot in slots {
            // Items without a placement stand left of the other trailing ones.
            let all = items.filter { $0.placement.slot == slot }
            let here = all.filter { !$0.isInner } + all.filter(\.isInner)
            // As recorded in OverflowMenus and ToolbarPlaces, the "More" menu is the last of these and stands left of a pinned item.
            let pinned = here.filter { $0.placement == .topBarPinnedTrailing }
            let shared = here.filter { $0.placement == .automatic }
                + here.filter { $0.placement != .automatic && $0.placement != .confirmationAction && !$0.placement.isSecondary && $0.placement != .topBarPinnedTrailing }
                + here.filter(\.placement.isSecondary)
            for (group, isProminent) in [(shared, false), (here.filter { $0.placement == .confirmationAction }, true), (pinned, false)] where group.contains(where: { !$0.nodes.isEmpty }) {
                var node = Node(kind: "row", children: group.flatMap(\.nodes).map { item in
                    guard item.isDone else { return item }
                    var item = item
                    (item.title, item.label, item.isSymbol) = ("checkmark", "Done", true)
                    // As recorded in EditInks, it has none of the room beside the symbols of other buttons. A label with steps of its own gets none.
                    item.steps.insert(.padding([0, 0, 0, 0]), at: 0)
                    item.labelSteps = (item.labelSteps ?? 0) + 1
                    return item
                })
                node.slot = slot.rawValue
                node.isProminent = isProminent
                result.append(node)
            }
        }
        return result
    }
}

extension ViewTree {
    /// Puts the bottom bar under a screen that has no navigation stack.
    func docked(_ nodes: [Node], since start: Reports.Mark) -> [Node] {
        let items = reports.removeBars(since: start)
        let bar = nodes.contains { $0.hides(.bottomBar) } ? [] : Node.bar(items, [.bottom, .keyboard])
        guard !bar.isEmpty else { return nodes }
        var column = Node(kind: "column", children: nodes + [Node(kind: "row", children: bar)])
        column.isDocked = true
        column.isFree = true
        column.ordered = true
        return [column]
    }

    /// What a failing check adds if the screen has items that no bar shows.
    var lostItems: String {
        reports.bars.contains(where: \.isLost)
            ? ". Some .toolbar items here are hidden, as on iOS: without a NavigationStack around it, a screen shows only .bottomBar and .keyboard items" : ""
    }
}
