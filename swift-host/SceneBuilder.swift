/// Several scenes in one app. An iPhone shows one window, and iOS opens the first scene in it.
@preconcurrency @MainActor @resultBuilder public enum SceneBuilder {
    @_alwaysEmitIntoClient public static func buildExpression<Content: Scene>(_ content: Content) -> Content { content }
    @_alwaysEmitIntoClient public static func buildBlock<Content: Scene>(_ content: Content) -> Content { content }
    @_alwaysEmitIntoClient public static func buildBlock<First: Scene, each More: Scene>(_ first: First, _ more: repeat each More) -> First { first }
    @_alwaysEmitIntoClient public static func buildLimitedAvailability(_ scene: some Scene) -> some Scene { scene }
}
