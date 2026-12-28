/// How a pushed or presented screen comes in. Screens change at once here, so this only names it.
@preconcurrency @MainActor public protocol NavigationTransition {}
public struct AutomaticNavigationTransition: NavigationTransition { public init() {} }
public struct ZoomNavigationTransition: NavigationTransition {}

extension NavigationTransition where Self == AutomaticNavigationTransition { public static var automatic: Self { Self() } }
extension NavigationTransition where Self == ZoomNavigationTransition {
    public static func zoom(sourceID: some Hashable, in namespace: Namespace.ID) -> Self { Self() }
}

extension View {
    public func navigationTransition(_ style: some NavigationTransition) -> some View { self }
    /// Where a zoom starts.
    public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID) -> some View { self }
}
