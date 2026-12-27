/// A screen shown over another one. The host keeps what is behind it only for the drawing.
final class Presentation {
    enum Style: String { case sheet, cover, alert, dialog }

    let style: Style
    /// Screens that views of this one show in turn.
    let next: [Node]
    /// What a swipe or a tap outside does. Nil if the app turned that off.
    let dismiss: (@MainActor () -> Void)?
    var backdrop: [Node] = []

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
}

extension ViewTree {
    /// Renders the group and, over the whole screen, the content if there is an ID. A new ID closes the old screen first.
    func present(
        over group: Group, _ style: Presentation.Style, id: AnyHashable?, onDismiss: (() -> Void)? = nil,
        close: @escaping @MainActor () -> Void, content: Group
    ) -> [Node] {
        var slot: PresentationSlot!
        var nodes = keep(beside: group) { (last: PresentationSlot?) in
            slot = last ?? PresentationSlot()
            return slot
        }
        let level = level
        slot.read()
        let isOther = id != nil && slot.id != nil && slot.id != id
        guard let id, !isOther else {
            slot.id = nil
            if level.showing === slot { level.showing = nil }
            // Once the old screen has heard that it is gone, the next build shows the new one.
            guard isOther else { return nodes }
            return nodes + render(beside: Group { $0.report({ [] }, as: { Report(appear: { slot.changed() }) }) })
        }
        guard level.showing == nil || level.showing === slot else {
            // UIKit shows one screen at a time and SwiftUI then resets the binding of the other.
            // If the app keeps it anyway, that screen comes once this one is gone.
            level.read()
            return report(first: true, { nodes }, as: { Report(appear: close) })
        }
        slot.id = id
        level.showing = slot
        if style == .dialog, !nodes.isEmpty { nodes[0].isAnchor = true }
        _ = report(first: true, { () -> [Node] in
            let screen = screen(style, id, slot, close, content)
            reports.presented.append(screen)
            return []
        }, as: {
            Report(disappear: {
                onDismiss?()
                level.changed()
            })
        })
        return nodes
    }

    private func screen(
        _ style: Presentation.Style, _ id: AnyHashable, _ slot: PresentationSlot, _ close: @escaping @MainActor () -> Void,
        _ content: Group
    ) -> Node {
        var children: [Node] = []
        let next = separately(slot, id) { children = render(content.closing(close)) }
        var options = SheetOptions()
        func read(_ nodes: [Node]) {
            for node in nodes {
                if let own = node.sheetOptions {
                    options.detent = options.detent ?? own.detent
                    options.background = options.background ?? own.background
                    options.cornerRadius = options.cornerRadius ?? own.cornerRadius
                    options.showsIndicator = options.showsIndicator ?? own.showsIndicator
                    options.isResizable = options.isResizable || own.isResizable
                    options.cancel = options.cancel ?? own.cancel
                    options.staysOpen = options.staysOpen || own.staysOpen
                }
                if let children = node.children { read(children) }
            }
        }
        read(children)
        options.showsIndicator = options.showsIndicator ?? options.isResizable
        let cancel = options.cancel
        let dismiss: @MainActor () -> Void = {
            cancel?()
            close()
        }
        let canDismiss = style == .dialog || style == .sheet && !options.staysOpen
        var node = Node(kind: "presentation", children: children)
        node.ordered = true
        if !environment.isEnabled, style == .sheet || style == .cover { node.disabled = true }
        node.sheetOptions = options
        node.presentation = Presentation(style: style, next: next, dismiss: canDismiss ? dismiss : nil)
        return node
    }
}

private struct ItemScreen<Item>: View {
    let item: Item
    let content: (Item) -> Group
    var body: Group { content(item) }
}

private extension Binding<Bool> {
    var id: AnyHashable? { wrappedValue ? true : nil }
}

extension View {
    public func sheet(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Group
    ) -> some View {
        presents(.sheet, isPresented, onDismiss, content)
    }

    public func sheet<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Group
    ) -> some View {
        presents(.sheet, item, onDismiss, content)
    }

    public func fullScreenCover(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> Group
    ) -> some View {
        presents(.cover, isPresented, onDismiss, content)
    }

    public func fullScreenCover<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Group
    ) -> some View {
        presents(.cover, item, onDismiss, content)
    }

    /// An iPhone shows a popover as a sheet.
    public func popover(
        isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping () -> Group
    ) -> some View {
        presents(.sheet, isPresented, nil, content)
    }

    public func popover<Item: Identifiable>(
        item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping (Item) -> Group
    ) -> some View {
        presents(.sheet, item, nil, content)
    }

    private func presents(
        _ style: Presentation.Style, _ isPresented: Binding<Bool>, _ onDismiss: (() -> Void)?, _ content: @escaping () -> Group
    ) -> Group {
        let group = group
        return Group { tree in
            tree.present(over: group, style, id: isPresented.id, onDismiss: onDismiss, close: { isPresented.wrappedValue = false },
                         content: Destination(content: content).group)
        }
    }

    private func presents<Item: Identifiable>(
        _ style: Presentation.Style, _ item: Binding<Item?>, _ onDismiss: (() -> Void)?, _ content: @escaping (Item) -> Group
    ) -> Group {
        let group = group
        return Group { tree in
            let value = item.wrappedValue
            return tree.present(over: group, style, id: value.map { AnyHashable($0.id) }, onDismiss: onDismiss, close: { item.wrappedValue = nil },
                                content: value.map { ItemScreen(item: $0, content: content).group } ?? Group([]))
        }
    }

    private func sheetOption(_ change: @escaping (inout SheetOptions) -> Void) -> Group {
        modify {
            var options = $0.sheetOptions ?? SheetOptions()
            change(&options)
            $0.sheetOptions = options
        }
    }

    /// A sheet opens at its smallest height.
    public func presentationDetents(_ detents: Set<PresentationDetent>) -> some View {
        sheetOption {
            $0.isResizable = detents.count > 1
            $0.detent = $0.detent ?? detents.min { $0.height < $1.height }
        }
    }
    public func presentationDetents(_ detents: Set<PresentationDetent>, selection: Binding<PresentationDetent>) -> some View {
        sheetOption {
            $0.isResizable = detents.count > 1
            $0.detent = $0.detent ?? selection.wrappedValue
        }
    }
    public func presentationDragIndicator(_ visibility: Visibility) -> some View {
        sheetOption { $0.showsIndicator = visibility == .automatic ? nil : visibility == .visible }
    }
    public func presentationBackground(_ color: Color) -> some View { sheetOption { $0.background = $0.background ?? color } }
    public func presentationBackground(_ material: Material) -> some View { presentationBackground(material.color) }
    public func presentationCornerRadius(_ radius: Double?) -> some View { sheetOption { $0.cornerRadius = $0.cornerRadius ?? radius } }
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        sheetOption { $0.staysOpen = $0.staysOpen || isDisabled }
    }
}

public enum Visibility: Hashable, Sendable, CaseIterable { case automatic, visible, hidden }

public enum PopoverAttachmentAnchor: Sendable {
    public enum Source: Sendable { case bounds }
    case rect(Source)
    case point(UnitPoint)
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
