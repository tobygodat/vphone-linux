import SwiftUI

extension View {
    public func navigationTitle(_ key: LocalizedStringKey) -> some View { navigationTitle(key.text()) }
    public func navigationSubtitle(_ key: LocalizedStringKey) -> some View { navigationSubtitle(key.text()) }
    public func navigationSubtitle(_ resource: LocalizedStringResource) -> some View { navigationSubtitle(Text(resource)) }
    public func navigationBarTitle(_ key: LocalizedStringKey) -> some View { navigationBarTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey, displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        navigationBarTitle(key.text(), displayMode: displayMode)
    }
    public func badge(_ key: LocalizedStringKey?) -> some View { badge(key.map { $0.text() }) }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> some View { accessibilityLabel(key.text()) }
    public func accessibilityHint(_ key: LocalizedStringKey) -> some View { self }
    public func accessibilityValue(_ key: LocalizedStringKey) -> some View { accessibilityValue(key.text()) }
    public func accessibilityAction(named key: LocalizedStringKey, _ handler: @escaping () -> Void) -> some View { self }
    public func help(_ key: LocalizedStringKey) -> some View { self }
}
