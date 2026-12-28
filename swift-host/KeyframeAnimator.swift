/// Moves a value along keyframes. With a trigger it does so once each time, or else for as long as a check or the live
/// preview moves the clock.
public struct KeyframeAnimator<Value, KeyframePath: Keyframes, Content: View>: View where KeyframePath.Value == Value {
    let initial: Value
    let trigger: Trigger?
    let repeats: Bool
    let content: (Value) -> Content
    let keyframes: (Value) -> KeyframePath
    @State private var starts = 0
    @State private var run = KeyframeRun<Value>()

    public init(
        initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (Value) -> Content,
        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath
    ) {
        (initial, trigger, repeats) = (initialValue, nil, repeating)
        (self.content, self.keyframes) = (content, keyframes)
    }
    public init(
        initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (Value) -> Content,
        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> KeyframePath
    ) {
        (initial, self.trigger, repeats) = (initialValue, Trigger(value: trigger), false)
        (self.content, self.keyframes) = (content, keyframes)
    }

    public var body: some View {
        let _ = starts
        content(run.value ?? initial)
            .onChange(of: trigger) { start() }
            .onAppear { if trigger == nil { start() } }
            .onDisappear { run.stop() }
    }

    private func start() {
        run.start(KeyframeTimeline(initialValue: initial) { keyframes(initial) }, repeats)
        starts += 1
    }
}

@MainActor final class KeyframeRun<Value> {
    private var timeline: KeyframeTimeline<Value>?
    private var repeats = false
    #if VPHONE_EVENTUALLY
    private var mover: KeyframeMover?
    private weak var record: Record?

    func start(_ timeline: KeyframeTimeline<Value>, _ repeats: Bool) {
        (self.timeline, self.repeats) = (timeline, repeats)
        stop()
        guard let motion = Motion.current, let record, timeline.duration > 0 else { return }
        mover = KeyframeMover(record, timeline.duration, repeats)
        motion.play(mover!)
    }
    func stop() {
        if let mover { Motion.current?.drop(mover) }
        mover = nil
    }
    /// Without the clock, keyframes are at their end, or still at their start if they have none.
    var value: Value? {
        record = Reading.record
        guard let mover, Motion.current?.holds == true else { return repeats ? nil : timeline?.value(progress: 1) }
        return timeline?.value(time: mover.time)
    }
    #else
    func start(_ timeline: KeyframeTimeline<Value>, _ repeats: Bool) { (self.timeline, self.repeats) = (timeline, repeats) }
    func stop() {}
    var value: Value? { repeats ? nil : timeline?.value(progress: 1) }
    #endif
}

#if VPHONE_EVENTUALLY
private final class KeyframeMover: Mover {
    private let duration: Double, repeats: Bool, start = Motion.clock
    init(_ record: Record, _ duration: Double, _ repeats: Bool) {
        (self.duration, self.repeats) = (duration, repeats)
        super.init(record)
    }
    var time: Double {
        // Without the last digits, half of a second is not a little less.
        let time = ((Motion.clock - start) * 1e9).rounded() / 1e9
        return repeats ? time.truncatingRemainder(dividingBy: duration) : min(time, duration)
    }
    override var isDone: Bool { !repeats && Motion.clock - start >= duration }
    override var running: [(Double, [Animation])] {
        let line = Animation.linear(duration: duration)
        return [(start, [repeats ? line.repeatForever(autoreverses: false) : line])]
    }
}
#endif

extension View {
    public func keyframeAnimator<Value>(
        initialValue: Value, repeating: Bool = true, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Value) -> some View,
        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>
    ) -> some View {
        let view = PlaceholderContentView<Self>(group: group)
        return KeyframeAnimator(initialValue: initialValue, repeating: repeating, content: { content(view, $0) }, keyframes: keyframes)
    }
    public func keyframeAnimator<Value>(
        initialValue: Value, trigger: some Equatable, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Value) -> some View,
        @KeyframesBuilder<Value> keyframes: @escaping (Value) -> some Keyframes<Value>
    ) -> some View {
        let view = PlaceholderContentView<Self>(group: group)
        return KeyframeAnimator(initialValue: initialValue, trigger: trigger, content: { content(view, $0) }, keyframes: keyframes)
    }
}
