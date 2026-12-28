// In a file of its own, so that only apps with such scenes get it.
extension Scene {
    public var _window: Group { SceneRoot(scene: self).group }
}

/// A scene that an app or package declares, as a view, so that it can have state of its own.
private struct SceneRoot<Content: Scene>: View {
    let scene: Content
    var body: Group { scene.body._window }
}
