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
        var isPointing = style == .dialog || style == .menu
        _ = report(first: true, { () -> [Node] in
            let screen = screen(style, id, slot, close, content)
            reports.presented.append(screen)
            if screen.presentation?.style == .popover { isPointing = true }
            return []
        }, as: {
            Report(disappear: {
                onDismiss?()
                level.changed()
            })
        })
        if isPointing, !nodes.isEmpty { nodes[0].isAnchor = true }
        return nodes
    }

    private func screen(
        _ style: Presentation.Style, _ id: AnyHashable, _ slot: PresentationSlot, _ close: @escaping @MainActor () -> Void,
        _ content: Group
    ) -> Node {
        var children: [Node] = []
        // A screen over another one has the window's scheme, or the one its own views ask for.
        let content = content.closing(close).environment { values in
            let scheme = slot.scheme ?? Appearance.scheme
            if values.colorScheme != scheme { values.colorScheme = scheme }
        }
        let next = separately(slot, id) {
            let start = reports.end
            children = docked(render(content), since: start)
            let wanted = slot.wantedScheme?(self)
            if wanted != slot.scheme {
                slot.scheme = wanted
                // This place is being built, so it would not hear of its own change.
                if let record = Reading.record { Changes.shared.add(record.reader(for: Reading.part)) }
            }
        }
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
                    options.adaptation = options.adaptation ?? own.adaptation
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
        let style = style == .popover ? options.adaptation ?? .sheet : style == .sheet && options.adaptation == .cover ? .cover : style
        let canDismiss = style == .dialog || style == .menu || (style == .sheet || style == .popover) && !options.staysOpen
        // Read from the storage, so that a sheet alone does not link Environment.swift.
        if style == .sheet || style == .cover || style == .popover, let size = environment.storage.values[.builtIn(.dynamicTypeSize)] {
            for index in children.indices where children[index].typeSize == nil { children[index].typeSize = "\(size)" }
        }
        var node = Node(kind: "presentation", children: children)
        node.ordered = true
        if !environment.isEnabled, style == .sheet || style == .cover || style == .popover { node.disabled = true }
        node.sheetOptions = options
        let presentation = Presentation(style: style, next: next, dismiss: canDismiss ? dismiss : nil)
        if let scheme = slot.scheme, scheme != Appearance.scheme { presentation.scheme = scheme }
        node.presentation = presentation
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

    /// An iPhone shows a popover as a sheet, unless its content asks for something else with `presentationCompactAdaptation`.
    public func popover(
        isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping () -> Group
    ) -> some View {
        presents(.popover, isPresented, nil, content)
    }

    public func popover<Item: Identifiable>(
        item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil,
        @ViewBuilder content: @escaping (Item) -> Group
    ) -> some View {
        presents(.popover, item, nil, content)
    }

    /// For content given as a function.
    @_disfavoredOverload public func sheet(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, content: @escaping () -> some View) -> some View {
        presents(.sheet, isPresented, onDismiss) { content().group }
    }
    @_disfavoredOverload public func sheet<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, content: @escaping (Item) -> some View
    ) -> some View {
        presents(.sheet, item, onDismiss) { content($0).group }
    }
    @_disfavoredOverload public func fullScreenCover(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, content: @escaping () -> some View) -> some View {
        presents(.cover, isPresented, onDismiss) { content().group }
    }
    @_disfavoredOverload public func fullScreenCover<Item: Identifiable>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, content: @escaping (Item) -> some View
    ) -> some View {
        presents(.cover, item, onDismiss) { content($0).group }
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
    public func presentationCornerRadius(_ radius: CGFloat?) -> some View {
        let radius = radius.map { Double($0) }
        return sheetOption { $0.cornerRadius = $0.cornerRadius ?? radius }
    }
    public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View {
        sheetOption { $0.staysOpen = $0.staysOpen || isDisabled }
    }
    public func presentationCompactAdaptation(_ adaptation: PresentationAdaptation) -> some View {
        sheetOption { $0.adaptation = $0.adaptation ?? adaptation.style }
    }
    /// An upright iPhone is compact only from side to side.
    public func presentationCompactAdaptation(
        horizontal: PresentationAdaptation, vertical: PresentationAdaptation
    ) -> some View { presentationCompactAdaptation(horizontal) }
}

public struct PresentationAdaptation: Sendable {
    fileprivate let style: Presentation.Style?
    public static let automatic = Self(style: nil), none = Self(style: .popover), popover = Self(style: .popover)
    public static let sheet = Self(style: .sheet), fullScreenCover = Self(style: .cover)
}

public enum PopoverAttachmentAnchor: Sendable {
    public enum Source: Sendable { case bounds }
    case rect(Source)
    case point(UnitPoint)
}
