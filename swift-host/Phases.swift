/// What starts an animator again when it changes.
struct Trigger: Equatable {
    let value: any Equatable
    static func == (a: Self, b: Self) -> Bool {
        func same<Value: Equatable>(_ value: Value) -> Bool { (b.value as? Value) == value }
        return same(a.value)
    }
}

/// The view that an animator changes.
public struct PlaceholderContentView<Value>: View {
    let group: Group
    public var body: some View { group }
}

/// Goes from one phase to the next with an animation each. With a trigger it goes around once, or else for as long as a check
/// or the live preview moves the clock.
public struct PhaseAnimator<Phase: Equatable, Content: View>: View {
    let phases: [Phase]
    let trigger: Trigger?
    let content: (Phase) -> Content
    let animation: (Phase) -> Animation?
    @State private var index = 0
    /// Like Apple, the content of the first phase is built once more when the view appears and after each round.
    @State private var rests = 0
    @State private var steps = PhaseSteps()

    public init(
        _ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (Phase) -> Content,
        animation: @escaping (Phase) -> Animation? = { _ in .default }
    ) {
        (self.phases, self.trigger) = (Array(phases), Trigger(value: trigger))
        (self.content, self.animation) = (content, animation)
    }
    public init(
        _ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (Phase) -> Content,
        animation: @escaping (Phase) -> Animation? = { _ in .default }
    ) {
        (self.phases, trigger) = (Array(phases), nil)
        (self.content, self.animation) = (content, animation)
    }

    public var body: some View {
        let _ = (rests, steps.watch())
        if !phases.isEmpty {
            content(phases[min(index, phases.count - 1)])
                .onChange(of: trigger) {
                    steps.round += 1
                    go(to: 1)
                }
                .onAppear { if trigger == nil { steps.start(phases.count) { turn() } } else { rests += 1 } }
                .onDisappear { steps.stop() }
        }
    }

    private func go(to next: Int) {
        let next = next % phases.count, round = steps.round
        withAnimation(animation(phases[next])) { index = next } completion: {
            guard round == steps.round else { return }
            if next == 0 { rests += 1 } else { go(to: next + 1) }
        }
    }

    /// The next step of a round without an end, and how long it takes.
    private func turn() -> Double {
        let next = (index + 1) % phases.count, animation = animation(phases[next])
        withAnimation(animation) { index = next }
        return max(1.0 / 60, animation?.curve.logicalLength ?? 0)
    }
}

/// The clock of one phase animator.
@MainActor final class PhaseSteps: Outside {
    var round = 0
    #if VPHONE_EVENTUALLY
    private var turn: (() -> Double)?
    private var key: ObjectIdentifier { ObjectIdentifier(self) }
    private var began = 0.0, turns = 0, count = 0

    func start(_ count: Int, _ turn: @escaping () -> Double) {
        guard Motion.current != nil else { return }
        (self.turn, self.count) = (turn, count)
        turns = 0
        Motion.alarms[key] = Motion.clock
    }
    func stop() {
        turn = nil
        (Motion.alarms[key], Motion.rounds[key]) = (nil, nil)
    }
    override func look() -> Bool {
        guard Motion.current?.holds == true, let turn, let due = Motion.alarms[key], due <= Motion.clock else { return false }
        Motion.alarms[key] = nil
        if turns == 0 { began = Motion.clock }
        let length = turn()
        turns += 1
        if turns == count { Motion.rounds[key] = Motion.clock + length - began }
        Motion.alarms[key] = max(due, Motion.clock - 1) + length
        return false
    }
    #else
    func start(_ count: Int, _ turn: @escaping () -> Double) {}
    func stop() {}
    #endif
}

extension View {
    public func phaseAnimator<Phase: Equatable>(
        _ phases: some Sequence<Phase>, trigger: some Equatable, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
        animation: @escaping (Phase) -> Animation? = { _ in .default }
    ) -> some View {
        let view = PlaceholderContentView<Self>(group: group)
        return PhaseAnimator(phases, trigger: trigger, content: { content(view, $0) }, animation: animation)
    }
    public func phaseAnimator<Phase: Equatable>(
        _ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> some View,
        animation: @escaping (Phase) -> Animation? = { _ in .default }
    ) -> some View {
        let view = PlaceholderContentView<Self>(group: group)
        return PhaseAnimator(phases, content: { content(view, $0) }, animation: animation)
    }
}
