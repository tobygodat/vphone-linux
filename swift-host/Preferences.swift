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
                let start = tree.reports.appearing.count
                defer { tree.putOwnActionsFirst(since: start) }
                return tree.collect(key, from: group) {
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
        layered(key, content) { .front($0, alignment) }
    }

    public func backgroundPreferenceValue<Key: PreferenceKey>(
        _ key: Key.Type = Key.self, alignment: Alignment = .center, @ViewBuilder _ content: @escaping (Key.Value) -> Group
    ) -> some View {
        layered(key, content) { .behind($0, alignment) }
    }

    private func layered<Key: PreferenceKey>(
        _ key: Key.Type, _ content: @escaping (Key.Value) -> Group, _ step: @escaping ([Node]) -> LayoutStep
    ) -> Group {
        let group = group
        return Group { tree in
            var value: Key.Value?
            let nodes = tree.collect(key, from: group) {
                value = $0
                return $0
            }
            let layer = tree.render(beside: PreferenceReader(value: value ?? key.defaultValue, content: content).group)
            return nodes.map { node in
                var node = node
                node.order(step(layer))
                return node
            }
        }
    }
}

private extension ViewTree {
    /// As on Apple, `onPreferenceChange` lets the actions around its view go before those of the views inside.
    func putOwnActionsFirst(since start: Int) {
        let inside = reports.appearing[start...]
        let own = inside.filter { Reporter.isAround(path, $0.place) }
        if own.count == inside.count { return }
        reports.appearing.replaceSubrange(start..., with: inside.filter { !Reporter.isAround(path, $0.place) } + own)
        choices += 1
    }
}
