private struct PreferredScheme: PreferenceKey {
    static var defaultValue: ColorScheme? { nil }
    static func reduce(value: inout ColorScheme?, nextValue: () -> ColorScheme?) { value = value ?? nextValue() }

    /// Gives the window the scheme that its views ask for. Returns whether they have to be built again for it.
    @MainActor static func settle(_ tree: ViewTree) -> Bool {
        let before = Appearance.scheme
        Appearance.preferred = tree.reports.preferences[Self.self] ?? nil
        guard Appearance.scheme != before else { return false }
        Appearance.apply(to: tree)
        return true
    }
}

extension View {
    /// Light or dark for the whole window, or for the sheet that this is in.
    public func preferredColorScheme(_ scheme: ColorScheme?) -> some View {
        let group = preference(key: PreferredScheme.self, value: scheme).group
        return Group { tree in
            tree.settleScheme = PreferredScheme.settle
            tree.level.wantedScheme = { $0.reports.preferences[PreferredScheme.self] ?? nil }
            return tree.render(group)
        }
    }

    public func colorScheme(_ scheme: ColorScheme) -> some View { group.colorScheme { $0 = scheme } }

    public func environment(_ path: WritableKeyPath<EnvironmentValues, ColorScheme>, _ value: ColorScheme) -> some View {
        path == \.colorScheme ? group.colorScheme { $0 = value } : group.environment { $0[keyPath: path] = value }
    }

    public func transformEnvironment(
        _ path: WritableKeyPath<EnvironmentValues, ColorScheme>, transform: @escaping (inout ColorScheme) -> Void
    ) -> some View {
        path == \.colorScheme ? group.colorScheme(transform) : group.environment { transform(&$0[keyPath: path]) }
    }
}

extension Group {
    /// Changes what the views inside read, and the colors they are drawn in.
    func colorScheme(_ change: @escaping (inout ColorScheme) -> Void) -> Group {
        let inside = environment { change(&$0.colorScheme) }
        return Group { tree in
            var scheme = tree.environment.colorScheme
            let around = scheme
            Reading.track { change(&scheme) }
            let nodes = tree.render(inside)
            guard scheme != around else { return nodes }
            return nodes.map { node in
                var node = node
                node.order(.effect("[\"scheme\",\"\(scheme == .dark ? "dark" : "light")\"]"))
                return node
            }
        }
    }
}
