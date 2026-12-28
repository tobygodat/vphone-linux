/// The windows of a scene with a modifier on them.
private struct ChangedScene: Scene { let content: Group }

extension Scene {
    @MainActor private func changed(_ change: (Group) -> some View) -> some Scene { ChangedScene(content: change(content).group) }

    public func onChange<Value: Equatable>(
        of value: Value, initial: Bool = false, _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some Scene {
        changed { $0.onChange(of: value, initial: initial, action) }
    }
    public func onChange(of value: some Equatable, initial: Bool = false, _ action: @escaping () -> Void) -> some Scene {
        changed { $0.onChange(of: value, initial: initial, action) }
    }
    @_disfavoredOverload public func onChange<Value: Equatable>(of value: Value, perform action: @escaping (_ newValue: Value) -> Void) -> some Scene {
        changed { $0.onChange(of: value, perform: action) }
    }
    public func environment<Value>(_ path: WritableKeyPath<EnvironmentValues, Value>, _ value: Value) -> some Scene {
        changed { $0.environment(path, value) }
    }
    public func environment<Object: AnyObject & Observable>(_ object: Object?) -> some Scene { changed { $0.environment(object) } }
    public func environmentObject<Object: ObservableObject>(_ object: Object) -> some Scene { changed { $0.environmentObject(object) } }
}
