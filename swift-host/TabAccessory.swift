/// How the view above a tab bar stands. Scrolling never moves it beside the tabs here, so it is always expanded.
public enum TabViewBottomAccessoryPlacement: Hashable, Sendable { case inline, expanded }

/// The view above the bar of a `TabView`.
final class TabAccessory {
    let view: Group, level: ObjectIdentifier
    init(view: Group, level: ObjectIdentifier) { (self.view, self.level) = (view, level) }
}

extension EnvironmentValues {
    public var tabViewBottomAccessoryPlacement: TabViewBottomAccessoryPlacement? {
        get { self[.accessoryPlacement, default: nil] }
        set { self[.accessoryPlacement, default: nil] = newValue }
    }
}

extension View {
    public func tabViewBottomAccessory(@ViewBuilder content: () -> Group) -> some View {
        tabViewBottomAccessory(isEnabled: true, content: content)
    }

    public func tabViewBottomAccessory(isEnabled: Bool, @ViewBuilder content: () -> Group) -> some View {
        let accessory = content(), tabs = group
        return Group { tree in
            let level = ObjectIdentifier(tree.level)
            return tree.render(tabs.environment {
                let view = accessory.environment { $0.tabViewBottomAccessoryPlacement = .expanded }
                $0[.tabAccessory, default: nil] = isEnabled ? TabAccessory(view: view, level: level) : nil
            })
        }
    }
}
