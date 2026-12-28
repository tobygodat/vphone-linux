/// A disclosure group for each element with children, however deep. Closed ones build none of the views inside.
public struct OutlineGroup: View {
    /// The IDs of all open elements, so that those in a closed group are still open when it opens again, as on iOS.
    @State private var open: Set<AnyHashable> = []
    private let rows: (Binding<Set<AnyHashable>>) -> Group

    public init<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>, @ViewBuilder content: @escaping (Data.Element) -> Group
    ) {
        rows = { Self.rows(data, id, children, content, $0) }
    }
    public init<Data: RandomAccessCollection>(
        _ data: Data, children: KeyPath<Data.Element, Data?>, @ViewBuilder content: @escaping (Data.Element) -> Group
    ) where Data.Element: Identifiable {
        self.init(data, id: \.id, children: children, content: content)
    }
    public init<Element, Data: RandomAccessCollection, ID: Hashable>(
        _ root: Element, id: KeyPath<Element, ID>, children: KeyPath<Element, Data?>, @ViewBuilder content: @escaping (Element) -> Group
    ) where Data.Element == Element {
        rows = { open in ForEach([root], id: id) { Self.row($0, id, children, content, open) }.group }
    }
    public init<Element: Identifiable, Data: RandomAccessCollection>(
        _ root: Element, children: KeyPath<Element, Data?>, @ViewBuilder content: @escaping (Element) -> Group
    ) where Data.Element == Element {
        self.init(root, id: \.id, children: children, content: content)
    }

    public var body: Group { rows($open) }

    private static func rows<Data: RandomAccessCollection, ID: Hashable>(
        _ data: Data, _ id: KeyPath<Data.Element, ID>, _ children: KeyPath<Data.Element, Data?>, _ content: @escaping (Data.Element) -> Group,
        _ open: Binding<Set<AnyHashable>>
    ) -> Group {
        ForEach(data, id: id) { row($0, id, children, content, open) }.group
    }

    private static func row<Data: RandomAccessCollection, ID: Hashable>(
        _ element: Data.Element, _ id: KeyPath<Data.Element, ID>, _ children: KeyPath<Data.Element, Data?>,
        _ content: @escaping (Data.Element) -> Group, _ open: Binding<Set<AnyHashable>>
    ) -> Group {
        guard let inside = element[keyPath: children] else { return content(element) }
        let key = AnyHashable(element[keyPath: id])
        let isOpen = Binding(get: { open.wrappedValue.contains(key) }, set: { isOpen in
            if isOpen { open.wrappedValue.insert(key) } else { open.wrappedValue.remove(key) }
        })
        return DisclosureGroup(isExpanded: isOpen) { rows(inside, id, children, content, open) } label: { content(element) }.group
    }
}
