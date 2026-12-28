/// The windows of a scene with a modifier on them.
private struct ChangedScene: Scene { let content: Group }

extension Scene {
    @MainActor private func changed(_ change: (Group) -> some View) -> some Scene { ChangedScene(content: change(content).group) }

    public func onChange<Value: Equatable>(
        of value: Value, initial: Bool = false, _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some Scene {
        watched(value) { first in
            Report(value: value, appear: initial || first != value ? {
                if initial { action(first, first) }
                if first != value { action(first, value) }
            } : nil, update: { last in
                guard let last = last as? Value, last != value else { return nil }
                return { action(last, value) }
            }, outerFirst: true)
        }
    }
    public func onChange(of value: some Equatable, initial: Bool = false, _ action: @escaping () -> Void) -> some Scene {
        onChange(of: value, initial: initial) { _, _ in action() }
    }
    @_disfavoredOverload public func onChange<Value: Equatable>(of value: Value, perform action: @escaping (_ newValue: Value) -> Void) -> some Scene {
        watched(value) { first in
            Report(value: (value, action), appear: first != value ? { action(value) } : nil, update: { last in
                guard let (last, action) = last as? (Value, (Value) -> Void), last != value else { return nil }
                return { action(value) }
            }, outerFirst: true)
        }
    }

    /// As recorded, a scene hears of a change before its views do. It starts in the background, before it has views.
    @MainActor private func watched<Value: Equatable>(_ value: Value, _ report: @escaping (_ first: Value) -> Report) -> some Scene {
        changed { content in
            Group { tree in
                let isStarting = !Launch.isActive && value as? ScenePhase == .inactive
                let first = isStarting ? ScenePhase.background as? Value ?? value : value
                return tree.report { tree.render(content) } as: { report(first) }
            }
        }
    }
    public func environment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some Scene {
        changed { $0.environment(path, value) }
    }
    public func environment<Object: AnyObject & Observable>(_ object: Object?) -> some Scene { changed { $0.environment(object) } }
    public func environmentObject<Object: ObservableObject>(_ object: Object) -> some Scene { changed { $0.environmentObject(object) } }
}
