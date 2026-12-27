// Every app links this file, because Node and ViewTree name these types. Presentation.swift and Alerts.swift hold the rest,
// which only apps that present something need.

/// A screen shown over another one. The host keeps what is behind it only for the drawing.
final class Presentation {
    enum Style: String { case sheet, cover, alert, dialog }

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
    /// What the Cancel button of a dialog does. iOS doesn't show that button and runs it for a tap outside.
    var cancel: (() -> Void)?
}

/// One place that can show a screen, and who is showing one over it.
final class PresentationSlot: Source {
    var id: AnyHashable?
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
