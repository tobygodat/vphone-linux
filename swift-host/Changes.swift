@_silgen_name("swift_host_rest") private func restHost() -> Int32

/// The work of one `.task`, for as long as its view stays with the same ID.
@MainActor private final class ViewTask<ID: Equatable> {
    let id: ID
    var task: Task<Void, Never>?
    init(_ id: ID) { self.id = id }
}

/// The `.task` actions that have not ended.
@MainActor final class RunningTasks {
    fileprivate var count = 0
    fileprivate var cancelled: [Task<Void, Never>] = []

    /// Runs what they can do now, without waiting for clocks. Returns whether anything ran.
    func rest() -> Bool {
        guard count > 0 else { return false }
        var ran = false
        while !cancelled.isEmpty {
            cancelled.removeFirst().cancel()
            if restHost() != 0 { ran = true }
        }
        return restHost() != 0 || ran
    }
}

extension View {
    /// Runs the action after a screen was built with another value than the screen before.
    public func onChange<Value: Equatable>(
        of value: Value, initial: Bool = false, _ action: @escaping (_ oldValue: Value, _ newValue: Value) -> Void
    ) -> some View {
        let group = group
        return Group { tree in
            tree.report { tree.render(group) } as: {
                Report(value: value, appear: initial ? { action(value, value) } : nil, update: { last in
                    guard let last = last as? Value, last != value else { return nil }
                    return { action(last, value) }
                })
            }
        }
    }

    public func onChange(of value: some Equatable, initial: Bool = false, _ action: @escaping () -> Void) -> some View {
        onChange(of: value, initial: initial) { _, _ in action() }
    }

    /// The older form runs the action from the screen before, which still holds that screen's values.
    @_disfavoredOverload
    public func onChange<Value: Equatable>(of value: Value, perform action: @escaping (_ newValue: Value) -> Void) -> some View {
        let group = group
        return Group { tree in
            tree.report { tree.render(group) } as: {
                Report(value: (value, action), update: { last in
                    guard let (last, action) = last as? (Value, (Value) -> Void), last != value else { return nil }
                    return { action(value) }
                })
            }
        }
    }

    public func task(priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor () async -> Void) -> some View {
        task(id: 0, priority: priority, action)
    }

    /// Runs the action when the view appears, and again when the ID changes. Cancels it when either ends.
    public func task<ID: Equatable>(
        id: ID, priority: TaskPriority = .userInitiated, _ action: @escaping @MainActor () async -> Void
    ) -> some View {
        let group = group
        return Group { tree in
            tree.report { tree.render(group) } as: {
                let running = tree.tasks
                let current = ViewTask(id)
                @MainActor func start() {
                    running.count += 1
                    current.task = Task.immediate(priority: priority) {
                        await action()
                        running.count -= 1
                    }
                }
                @MainActor func cancel(_ old: ViewTask<ID>) {
                    if let task = old.task { running.cancelled.append(task) }
                }
                return Report(value: current, appear: start, disappear: { cancel(current) }, update: { last in
                    guard let last = last as? ViewTask<ID> else { return nil }
                    guard last.id != current.id else {
                        current.task = last.task
                        return nil
                    }
                    return {
                        start()
                        cancel(last)
                    }
                })
            }
        }
    }
}
