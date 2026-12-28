extension Button {
    public init(role: ButtonRole?, action: @escaping () -> Void, @ViewBuilder label: () -> Group) {
        self.init(body: Self.styled(role: role, label: label(), .anyViews, action: action))
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, role: ButtonRole?, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Text(String(title)) }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, systemImage: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
    }
}

/// The title, message and buttons of an alert or dialog, in the order in which iOS shows them.
@MainActor private struct Message {
    var title: Text?
    var message = Group([])
    var actions: Group
    /// `Alert` and `ActionSheet` close before the button's action runs. The newer forms close after it.
    var closesFirst = false

    func nodes(_ style: Presentation.Style, close: @escaping @MainActor () -> Void) -> Group {
        ViewBuilder.pair(message, actions) { message, actions in
            // As recorded, an alert shows only the first text of its message, without its look, wherever it is in there.
            let first = message.lazy.flatMap { $0.leaves() }.first { $0.kind == "text" && !$0.isSymbol }
            var texts = first.map { [Node(kind: "text", title: $0.title)] } ?? []
            if let title { texts.insert(Node(kind: "text", title: title.title, font: .headline), at: 0) }
            let others = actions.filter { $0.enter != nil }
            var buttons = actions.filter { $0.kind == "button" }
            var cancel = buttons.filter { $0.role == .cancel }
            buttons.removeAll { $0.role == .cancel }
            let dismissal = cancel.first?.tap
            if style == .dialog {
                cancel = []
            } else if buttons.isEmpty && cancel.isEmpty {
                buttons = [Node(kind: "button", title: "OK", tap: {})]
            } else if cancel.isEmpty, buttons.contains(where: { $0.role == .destructive }) {
                cancel = [Node(kind: "button", title: "Cancel", tap: {}, extras: NodeExtrasBox(NodeExtras(role: .cancel)))]
            }
            buttons = buttons.count == 1 ? cancel + buttons : buttons + cancel
            for index in buttons.indices {
                let action = buttons[index].tap
                buttons[index].style = nil
                buttons[index].tap = closesFirst ? { close(); action?() } : { action?(); close() }
            }
            var nodes = texts + others + buttons
            if style == .dialog, !nodes.isEmpty { nodes[0].sheetOptions = SheetOptions(cancel: dismissal) }
            return nodes
        }
    }
}

private extension View {
    func shows(_ style: Presentation.Style, id: @escaping () -> AnyHashable?, close: @escaping @MainActor () -> Void, _ message: @escaping () -> Message) -> Group {
        let group = group
        return Group { tree in
            tree.present(over: group, style, id: id(), close: close, content: Group { tree in
                tree.render(Reading.track(message).nodes(style, close: close).withoutButtonMaker)
            })
        }
    }

    func shows(_ style: Presentation.Style, _ isPresented: Binding<Bool>, _ message: @escaping () -> Message) -> Group {
        shows(style, id: { isPresented.wrappedValue ? true : nil }, close: { isPresented.wrappedValue = false }, message)
    }
}

extension View {
    public func alert(_ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group) -> some View {
        shows(.alert, isPresented) { Message(title: title, actions: actions()) }
    }
    public func alert(
        _ title: Text, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group, @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        shows(.alert, isPresented) { Message(title: title, message: message(), actions: actions()) }
    }
    public func alert<Value>(
        _ title: Text, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        shows(.alert, isPresented) { Message(title: title, actions: data.map(actions) ?? Group([])) }
    }
    public func alert<Value>(
        _ title: Text, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group,
        @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        shows(.alert, isPresented) {
            Message(title: title, message: data.map(message) ?? Group([]), actions: data.map(actions) ?? Group([]))
        }
    }

    @_disfavoredOverload
    public func alert(_ title: some StringProtocol, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group) -> some View {
        alert(Text(String(title)), isPresented: isPresented, actions: actions)
    }
    @_disfavoredOverload public func alert(
        _ title: some StringProtocol, isPresented: Binding<Bool>, @ViewBuilder actions: @escaping () -> Group, @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        alert(Text(String(title)), isPresented: isPresented, actions: actions, message: message)
    }
    @_disfavoredOverload public func alert<Value>(
        _ title: some StringProtocol, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        alert(Text(String(title)), isPresented: isPresented, presenting: data, actions: actions)
    }
    @_disfavoredOverload public func alert<Value>(
        _ title: some StringProtocol, isPresented: Binding<Bool>, presenting data: Value?, @ViewBuilder actions: @escaping (Value) -> Group,
        @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        alert(Text(String(title)), isPresented: isPresented, presenting: data, actions: actions, message: message)
    }
    public func alert<Failure: LocalizedError>(
        isPresented: Binding<Bool>, error: Failure?, @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        alert(Text(verbatim: error?.errorDescription ?? ""), isPresented: isPresented, actions: actions)
    }
    public func alert<Failure: LocalizedError>(
        isPresented: Binding<Bool>, error: Failure?, @ViewBuilder actions: @escaping (Failure) -> Group,
        @ViewBuilder message: @escaping (Failure) -> Group
    ) -> some View {
        alert(Text(verbatim: error?.errorDescription ?? ""), isPresented: isPresented, presenting: error, actions: actions, message: message)
    }

    public func alert(isPresented: Binding<Bool>, content: @escaping () -> Alert) -> some View {
        shows(.alert, isPresented) { content().message }
    }
    public func alert<Item: Identifiable>(item: Binding<Item?>, content: @escaping (Item) -> Alert) -> some View {
        shows(.alert, id: { item.wrappedValue.map { AnyHashable($0.id) } }, close: { item.wrappedValue = nil }) {
            item.wrappedValue.map { content($0).message } ?? Message(actions: Group([]))
        }
    }

    public func confirmationDialog(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        shows(.dialog, isPresented) { Message(title: titleVisibility == .visible ? title : nil, actions: actions()) }
    }
    public func confirmationDialog(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group,
        @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        shows(.dialog, isPresented) { Message(title: titleVisibility == .visible ? title : nil, message: message(), actions: actions()) }
    }
    public func confirmationDialog<Value>(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility) { data.map(actions) ?? Group([]) }
    }
    public func confirmationDialog<Value>(
        _ title: Text, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group, @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: titleVisibility) { data.map(actions) ?? Group([]) } message: {
            data.map(message) ?? Group([])
        }
    }

    @_disfavoredOverload public func confirmationDialog(
        _ title: some StringProtocol, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group
    ) -> some View {
        confirmationDialog(Text(String(title)), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions)
    }
    @_disfavoredOverload public func confirmationDialog(
        _ title: some StringProtocol, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, @ViewBuilder actions: @escaping () -> Group,
        @ViewBuilder message: @escaping () -> Group
    ) -> some View {
        confirmationDialog(Text(String(title)), isPresented: isPresented, titleVisibility: titleVisibility, actions: actions, message: message)
    }
    @_disfavoredOverload public func confirmationDialog<Value>(
        _ title: some StringProtocol, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(Text(String(title)), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions)
    }
    @_disfavoredOverload public func confirmationDialog<Value>(
        _ title: some StringProtocol, isPresented: Binding<Bool>, titleVisibility: Visibility = .automatic, presenting data: Value?,
        @ViewBuilder actions: @escaping (Value) -> Group, @ViewBuilder message: @escaping (Value) -> Group
    ) -> some View {
        confirmationDialog(Text(String(title)), isPresented: isPresented, titleVisibility: titleVisibility, presenting: data, actions: actions, message: message)
    }

    public func actionSheet(isPresented: Binding<Bool>, content: @escaping () -> ActionSheet) -> some View {
        shows(.dialog, isPresented) { content().message }
    }
    public func actionSheet<Item: Identifiable>(item: Binding<Item?>, content: @escaping (Item) -> ActionSheet) -> some View {
        shows(.dialog, id: { item.wrappedValue.map { AnyHashable($0.id) } }, close: { item.wrappedValue = nil }) {
            item.wrappedValue.map { content($0).message } ?? Message(actions: Group([]))
        }
    }
}

@preconcurrency @MainActor public struct Alert {
    @preconcurrency @MainActor public struct Button {
        fileprivate let group: Group
        private init(_ label: Text, _ role: ButtonRole?, _ action: (() -> Void)?) {
            group = SwiftUI.Button(role: role, action: action ?? {}) { label }.body
        }
        public static func `default`(_ label: Text, action: (() -> Void)? = {}) -> Self { Self(label, nil, action) }
        public static func cancel(_ label: Text, action: (() -> Void)? = {}) -> Self { Self(label, .cancel, action) }
        public static func cancel(_ action: (() -> Void)? = {}) -> Self { Self(Text(verbatim: "Cancel"), .cancel, action) }
        public static func destructive(_ label: Text, action: (() -> Void)? = {}) -> Self { Self(label, .destructive, action) }
    }

    fileprivate let message: Message

    public init(title: Text, message: Text? = nil, dismissButton: Button? = nil) {
        self.message = Message(title: title, message: message?.body ?? Group([]), actions: dismissButton?.group ?? Group([]), closesFirst: true)
    }
    public init(title: Text, message: Text? = nil, primaryButton: Button, secondaryButton: Button) {
        self.message = Message(title: title, message: message?.body ?? Group([]),
                               actions: ViewBuilder.buildBlock(primaryButton.group, secondaryButton.group), closesFirst: true)
    }
}

@preconcurrency @MainActor public struct ActionSheet {
    public typealias Button = Alert.Button
    fileprivate let message: Message

    public init(title: Text, message: Text? = nil, buttons: [Button] = [.cancel()]) {
        let actions = buttons.reduce(Group([])) { ViewBuilder.buildBlock($0, $1.group) }
        self.message = Message(title: title, message: message?.body ?? Group([]), actions: actions, closesFirst: true)
    }
}
