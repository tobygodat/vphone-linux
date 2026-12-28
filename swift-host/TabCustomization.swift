/// Which tabs a person moved or hid. Only an iPad and a Mac let them, so on an iPhone it stays as the app made it.
public struct TabViewCustomization: Codable, Equatable, Sendable {
    public init() {}
    public mutating func resetVisibility() {}
    public mutating func resetSectionOrder() {}
}

extension Tab {
    public func customizationID(_ id: String) -> Self { self }
    public func defaultVisibility(_ visibility: Visibility, for placements: AdaptableTabBarPlacement...) -> Self { self }
}

/// The two forms of a bar that is also a sidebar. An iPhone only has the tab bar.
public struct AdaptableTabBarPlacement: Hashable, Sendable {
    let name: String
    public static let automatic = Self(name: "automatic"), tabBar = Self(name: "tabBar"), sidebar = Self(name: "sidebar")
}

extension View {
    public func tabViewCustomization(_ customization: Binding<TabViewCustomization>?) -> some View { self }
}
