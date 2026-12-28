import SwiftUI

extension View {
    public func navigationTitle(_ key: LocalizedStringKey) -> some View { navigationTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey) -> some View { navigationBarTitle(key.text()) }
    public func navigationBarTitle(_ key: LocalizedStringKey, displayMode: NavigationBarItem.TitleDisplayMode) -> some View {
        navigationBarTitle(key.text(), displayMode: displayMode)
    }
    public func accessibilityLabel(_ key: LocalizedStringKey) -> some View { accessibilityLabel(key.text()) }
    public func accessibilityHint(_ key: LocalizedStringKey) -> some View { self }
}
