/// The action of the nearest `.refreshable`, for views that offer their own way to refresh.
@preconcurrency @MainActor public struct RefreshAction: Sendable {
    fileprivate let source: RefreshSource
    public func callAsFunction() async { await source.action() }
}

/// Stays the same object from build to build, so that a new closure doesn't run the views inside again.
@MainActor private final class RefreshSource {
    var action: @MainActor () async -> Void = {}
}

private struct RefreshKey: EnvironmentKey { static var defaultValue: RefreshAction? { nil } }

extension EnvironmentValues {
    public var refresh: RefreshAction? { self[RefreshKey.self] }
}

extension View {
    /// Runs only when a view inside calls the `refresh` action of its environment: a check can't pull a list down.
    public func refreshable(action: @escaping @MainActor () async -> Void) -> some View {
        let group = group
        return Group { tree in
            tree.keep { (last: RefreshSource?) in
                let source = last ?? RefreshSource()
                source.action = action
                return source
            } _: { source in
                tree.render(group.environment { $0[RefreshKey.self] = RefreshAction(source: source) })
            }
        }
    }
}
