public protocol PreferenceKey {
    associatedtype Value
    static var defaultValue: Value { get }
    static func reduce(value: inout Value, nextValue: () -> Value)
}

extension PreferenceKey where Value: ExpressibleByNilLiteral {
    public static var defaultValue: Value { nil }
}

/// The values that views have written so far, joined in view order.
struct PreferenceValues {
    private struct Entry {
        let value: Any
        let add: (inout PreferenceValues) -> Void
    }
    private var values: [ObjectIdentifier: Entry] = [:]

    subscript<Key: PreferenceKey>(key: Key.Type) -> Key.Value? {
        get { values[ObjectIdentifier(key)]?.value as? Key.Value }
        set { values[ObjectIdentifier(key)] = newValue.map { value in Entry(value: value) { $0.add(value, for: key) } } }
    }

    /// Joins what a whole view wrote behind these.
    mutating func add(_ others: PreferenceValues) {
        if values.isEmpty { return values = others.values }
        for entry in others.values.values { entry.add(&self) }
    }

    mutating func add<Key: PreferenceKey>(_ value: Key.Value, for key: Key.Type) {
        guard var joined = self[key] else { return self[key] = value }
        Key.reduce(value: &joined) { value }
        self[key] = joined
    }
}

/// Runs the closure in a body of its own, so that only what the closure reads runs it again.
private struct PreferenceReader<Value>: View {
    let value: Value
    let content: (Value) -> Group
    var body: Group { content(value) }
}

private extension ViewTree {
    /// Renders the content, takes the value it wrote for the key and writes what `change` makes of it instead.
    func collect<Key: PreferenceKey>(_ key: Key.Type, from group: Group, _ change: (Key.Value?) -> Key.Value?) -> [Node] {
        let outer = reports.preferences[key]
        reports.preferences[key] = nil
        let nodes = render(group)
        let value = change(reports.preferences[key])
        reports.preferences[key] = outer
        if let value { reports.preferences.add(value, for: key) }
        return nodes
    }
}

extension View {
    /// Replaces what the views inside wrote.
    public func preference<Key: PreferenceKey>(key: Key.Type = Key.self, value: Key.Value) -> some View {
        let group = group
        return Group { $0.collect(key, from: group) { _ in value } }
    }

    public func transformPreference<Key: PreferenceKey>(_ key: Key.Type = Key.self, _ change: @escaping (inout Key.Value) -> Void) -> some View {
        let group = group
        return Group { tree in
            tree.collect(key, from: group) { written in
                var value = written ?? key.defaultValue
                Reading.track { change(&value) }
                return value
            }
        }
    }

    /// Runs the action when the value differs from the last screen. Nothing runs until a view writes the key.
    public func onPreferenceChange<Key: PreferenceKey>(_ key: Key.Type = Key.self, perform action: @escaping (Key.Value) -> Void) -> some View
        where Key.Value: Equatable {
        let group = group
        return Group { tree in
            var value: Key.Value?
            return tree.report {
                tree.collect(key, from: group) {
                    value = $0
                    return $0
                }
            } as: {
                Report(value: value, appear: value.map { value in { action(value) } }, update: { last in
                    guard let last = last as? Key.Value?, last != value else { return nil }
                    return { action(value ?? key.defaultValue) }
                }, outerFirst: true)
            }
        }
    }

    public func overlayPreferenceValue<Key: PreferenceKey>(
        _ key: Key.Type = Key.self, alignment: Alignment = .center, @ViewBuilder _ content: @escaping (Key.Value) -> Group
    ) -> some View {
        layered(key, alignment, content) { back, front in
            [Node(kind: "layers", children: back + front, layerAlignment: alignment)]
        }
    }

    public func backgroundPreferenceValue<Key: PreferenceKey>(
        _ key: Key.Type = Key.self, alignment: Alignment = .center, @ViewBuilder _ content: @escaping (Key.Value) -> Group
    ) -> some View {
        layered(key, alignment, content) { nodes, back in
            nodes.map { node in
                var node = node
                node.order(.behind(back, alignment))
                return node
            }
        }
    }

    private func layered<Key: PreferenceKey>(
        _ key: Key.Type, _ alignment: Alignment, _ content: @escaping (Key.Value) -> Group, _ join: @escaping ([Node], [Node]) -> [Node]
    ) -> Group {
        let group = group
        return Group { tree in
            var value: Key.Value?
            let nodes = tree.collect(key, from: group) {
                value = $0
                return $0
            }
            return join(nodes, tree.render(beside: PreferenceReader(value: value ?? key.defaultValue, content: content).group))
        }
    }
}
