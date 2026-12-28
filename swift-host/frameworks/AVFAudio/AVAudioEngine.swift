import Foundation

public typealias AVAudioNodeCompletionHandler = @Sendable () -> Void
public typealias AVAudioNodeTapBlock = (AVAudioPCMBuffer, AVAudioTime) -> Void

extension Notification.Name {
    /// Nothing changes the outputs, so nothing posts this.
    public static let AVAudioEngineConfigurationChange = Notification.Name("AVAudioEngineConfigurationChangeNotification")
}

open class AVAudioNode: NSObject, @unchecked Sendable {
    open internal(set) weak var engine: AVAudioEngine?
    fileprivate var format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    open func inputFormat(forBus bus: AVAudioNodeBus) -> AVAudioFormat { format }
    open func outputFormat(forBus bus: AVAudioNodeBus) -> AVAudioFormat { format }
    open var numberOfInputs: Int { 1 }
    open var numberOfOutputs: Int { 1 }
    open var latency: TimeInterval { 0 }
    open var lastRenderTime: AVAudioTime? {
        engine?.started.map { AVAudioTime(sampleTime: AVAudioFramePosition(_seconds(since: $0) * format.sampleRate), atRate: format.sampleRate) }
    }
    open func installTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block tapBlock: @escaping AVAudioNodeTapBlock) {
        _reached("AVAudioNode.installTap", "no sound passes, so the tap is never called")
    }
    open func removeTap(onBus bus: AVAudioNodeBus) {}
    open func reset() {}
    /// The engine starts, pauses or stops.
    func engineChanged() {}
}

private func _seconds(since start: DispatchTime) -> Double { Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9 }

public protocol AVAudioMixing: AnyObject {
    var volume: Float { get set }
    var pan: Float { get set }
}

open class AVAudioMixerNode: AVAudioNode, AVAudioMixing, @unchecked Sendable {
    open var outputVolume: Float = 1
    open var volume: Float = 1
    open var pan: Float = 0
    public override init() {}
    open var nextAvailableInputBus: AVAudioNodeBus {
        var bus = 0
        while engine?.inputConnectionPoint(for: self, inputBus: bus) != nil { bus += 1 }
        return bus
    }
}

open class AVAudioIONode: AVAudioNode, @unchecked Sendable {
    open private(set) var isVoiceProcessingEnabled = false
    open func setVoiceProcessingEnabled(_ enabled: Bool) throws { isVoiceProcessingEnabled = enabled }
}
open class AVAudioOutputNode: AVAudioIONode, @unchecked Sendable {}
/// A microphone that gives nothing.
open class AVAudioInputNode: AVAudioIONode, AVAudioMixing, @unchecked Sendable {
    open var volume: Float = 1
    open var pan: Float = 0
    open var isVoiceProcessingBypassed = false
    open var isVoiceProcessingAGCEnabled = true
    open var isVoiceProcessingInputMuted = false
    override init() {
        super.init()
        format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    }
    open override func installTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block tapBlock: @escaping AVAudioNodeTapBlock) {
        _reached("AVAudioInputNode.installTap", "there is no microphone, so the tap is never called")
    }
}

open class AVAudioConnectionPoint: NSObject, @unchecked Sendable {
    open private(set) weak var node: AVAudioNode?
    public let bus: AVAudioNodeBus
    public init(node: AVAudioNode, bus: AVAudioNodeBus) { (self.node, self.bus) = (node, bus) }
}

/// Keeps its nodes and connections, and plays them in silence.
open class AVAudioEngine: NSObject, @unchecked Sendable {
    private struct Wire {
        let from: AVAudioNode, output: AVAudioNodeBus, to: AVAudioNode, input: AVAudioNodeBus
    }
    private var wires: [Wire] = []
    open private(set) var attachedNodes: Set<AVAudioNode> = []
    fileprivate private(set) var started: DispatchTime?
    open var isAutoShutdownEnabled = false
    open var isRunning: Bool { started != nil }
    open private(set) lazy var outputNode = own(AVAudioOutputNode())
    open private(set) lazy var inputNode = own(AVAudioInputNode())
    open private(set) lazy var mainMixerNode = {
        let mixer = own(AVAudioMixerNode())
        connect(mixer, to: outputNode, format: nil)
        return mixer
    }()

    public override init() { super.init() }

    private func own<Node: AVAudioNode>(_ node: Node) -> Node {
        attach(node)
        return node
    }
    open func attach(_ node: AVAudioNode) {
        attachedNodes.insert(node)
        node.engine = self
    }
    open func detach(_ node: AVAudioNode) {
        wires.removeAll { $0.from === node || $0.to === node }
        attachedNodes.remove(node)
        node.engine = nil
        node.engineChanged()
    }

    open func connect(_ node1: AVAudioNode, to node2: AVAudioNode, format: AVAudioFormat?) {
        connect(node1, to: node2, fromBus: 0, toBus: (node2 as? AVAudioMixerNode)?.nextAvailableInputBus ?? 0, format: format)
    }
    open func connect(_ node1: AVAudioNode, to node2: AVAudioNode, fromBus bus1: AVAudioNodeBus, toBus bus2: AVAudioNodeBus, format: AVAudioFormat?) {
        connect(node1, to: [AVAudioConnectionPoint(node: node2, bus: bus2)], fromBus: bus1, format: format)
    }
    open func connect(_ sourceNode: AVAudioNode, to destNodes: [AVAudioConnectionPoint], fromBus sourceBus: AVAudioNodeBus, format: AVAudioFormat?) {
        disconnectNodeOutput(sourceNode, bus: sourceBus)
        if let format, !(sourceNode is AVAudioIONode) { sourceNode.format = format }
        for point in destNodes {
            guard let node = point.node else { continue }
            disconnectNodeInput(node, bus: point.bus)
            wires.append(Wire(from: sourceNode, output: sourceBus, to: node, input: point.bus))
        }
    }
    open func disconnectNodeInput(_ node: AVAudioNode) { wires.removeAll { $0.to === node } }
    open func disconnectNodeInput(_ node: AVAudioNode, bus: AVAudioNodeBus) { wires.removeAll { $0.to === node && $0.input == bus } }
    open func disconnectNodeOutput(_ node: AVAudioNode) { wires.removeAll { $0.from === node } }
    open func disconnectNodeOutput(_ node: AVAudioNode, bus: AVAudioNodeBus) { wires.removeAll { $0.from === node && $0.output == bus } }
    open func inputConnectionPoint(for node: AVAudioNode, inputBus bus: AVAudioNodeBus) -> AVAudioConnectionPoint? {
        wires.first { $0.to === node && $0.input == bus }.map { AVAudioConnectionPoint(node: $0.from, bus: $0.output) }
    }
    open func outputConnectionPoints(for node: AVAudioNode, outputBus bus: AVAudioNodeBus) -> [AVAudioConnectionPoint] {
        wires.filter { $0.from === node && $0.output == bus }.map { AVAudioConnectionPoint(node: $0.to, bus: $0.input) }
    }

    open func prepare() {}
    open func start() throws {
        _reached("AVAudioEngine", "nothing is heard")
        if started == nil { move(.now()) }
    }
    open func pause() { move(nil) }
    open func stop() { move(nil) }
    open func reset() { for node in attachedNodes { node.reset() } }
    private func move(_ time: DispatchTime?) {
        started = time
        for node in attachedNodes { node.engineChanged() }
    }
}

public struct AVAudioPlayerNodeBufferOptions: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let loops = AVAudioPlayerNodeBufferOptions(rawValue: 1)
    public static let interrupts = AVAudioPlayerNodeBufferOptions(rawValue: 2)
    public static let interruptsAtLoop = AVAudioPlayerNodeBufferOptions(rawValue: 4)
}
public enum AVAudioPlayerNodeCompletionCallbackType: Int, Sendable { case dataConsumed, dataRendered, dataPlayedBack }
public typealias AVAudioPlayerNodeCompletionHandler = @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void

/// Takes as long as its sounds would, and calls each one's handler at its end, away from the main thread.
open class AVAudioPlayerNode: AVAudioNode, AVAudioMixing, @unchecked Sendable {
    private final class Sound: Sendable {
        let start: Double?, length: Double, loops: Bool, done: @Sendable () -> Void
        init(start: Double?, length: Double, loops: Bool, done: @escaping @Sendable () -> Void) {
            (self.start, self.length, self.loops, self.done) = (start, length, loops, done)
        }
    }
    private static let calls = DispatchQueue(label: "vphone.AVAudioPlayerNode")
    open var volume: Float = 1
    open var pan: Float = 0
    private let lock = NSRecursiveLock()
    private var sounds: [Sound] = []
    /// When the first sound ends, and the time now, both in seconds that the node has played.
    private var end = 0.0, played = 0.0
    private var since: DispatchTime?
    private var timer: DispatchWorkItem?
    private var playing = false

    public override init() {}
    deinit { timer?.cancel() }

    open var isPlaying: Bool { lock.withLock { playing } }
    open func play() { change { $0.playing = true } }
    open func play(at when: AVAudioTime?) { play() }
    open func pause() { change { $0.playing = false } }
    open func stop() {
        change {
            $0.clear()
            ($0.playing, $0.played) = (false, 0)
        }
    }
    open func prepare(withFrameCount frameCount: AVAudioFrameCount) {}
    open override func reset() { change { $0.clear() } }
    override func engineChanged() { change { _ in } }

    open func playerTime(forNodeTime nodeTime: AVAudioTime) -> AVAudioTime? {
        lock.withLock {
            guard playing else { return nil }
            let time = played + (since.map(_seconds(since:)) ?? 0)
            return AVAudioTime(sampleTime: AVAudioFramePosition(time * format.sampleRate), atRate: format.sampleRate)
        }
    }

    open func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionHandler: AVAudioNodeCompletionHandler? = nil) {
        scheduleBuffer(buffer, at: nil, options: [], completionHandler: completionHandler)
    }
    open func scheduleBuffer(_ buffer: AVAudioPCMBuffer, completionCallbackType callbackType: AVAudioPlayerNodeCompletionCallbackType,
                             completionHandler: AVAudioPlayerNodeCompletionHandler? = nil) {
        scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: callbackType, completionHandler: completionHandler)
    }
    open func scheduleBuffer(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime?, options: AVAudioPlayerNodeBufferOptions = [],
                             completionHandler: AVAudioNodeCompletionHandler? = nil) {
        add(Double(buffer.frameLength) / buffer.format.sampleRate, when, options) { completionHandler?() }
    }
    open func scheduleBuffer(_ buffer: AVAudioPCMBuffer, at when: AVAudioTime?, options: AVAudioPlayerNodeBufferOptions = [],
                             completionCallbackType callbackType: AVAudioPlayerNodeCompletionCallbackType, completionHandler: AVAudioPlayerNodeCompletionHandler? = nil) {
        add(Double(buffer.frameLength) / buffer.format.sampleRate, when, options) { completionHandler?(callbackType) }
    }
    open func scheduleFile(_ file: AVAudioFile, at when: AVAudioTime?, completionHandler: AVAudioNodeCompletionHandler? = nil) {
        add(Double(file.length) / file.processingFormat.sampleRate, when, []) { completionHandler?() }
    }
    open func scheduleFile(_ file: AVAudioFile, at when: AVAudioTime?, completionCallbackType callbackType: AVAudioPlayerNodeCompletionCallbackType,
                           completionHandler: AVAudioPlayerNodeCompletionHandler? = nil) {
        add(Double(file.length) / file.processingFormat.sampleRate, when, []) { completionHandler?(callbackType) }
    }
    open func scheduleSegment(_ file: AVAudioFile, startingFrame startFrame: AVAudioFramePosition, frameCount numberFrames: AVAudioFrameCount,
                              at when: AVAudioTime?, completionHandler: AVAudioNodeCompletionHandler? = nil) {
        add(Double(numberFrames) / file.processingFormat.sampleRate, when, []) { completionHandler?() }
    }

    private func add(_ length: Double, _ when: AVAudioTime?, _ options: AVAudioPlayerNodeBufferOptions, _ done: @escaping @Sendable () -> Void) {
        let start = when.flatMap { $0.isSampleTimeValid && $0.sampleRate > 0 ? Double($0.sampleTime) / $0.sampleRate : nil }
        change {
            if !options.isDisjoint(with: [.interrupts, .interruptsAtLoop]) { $0.clear() }
            $0.sounds.append(Sound(start: start, length: length, loops: options.contains(.loops), done: done))
            if $0.sounds.count == 1 { $0.begin() }
        }
    }
    /// Sounds that are cut off are done as well, as on iOS.
    private func clear() {
        for sound in sounds { Self.calls.async(execute: sound.done) }
        sounds = []
    }
    private func begin() {
        guard let first = sounds.first else { return }
        end = max(played, first.start ?? played) + first.length
    }

    private func change(_ body: (AVAudioPlayerNode) -> Void) {
        lock.withLock {
            if let since { played += _seconds(since: since) }
            since = nil
            body(self)
            timer?.cancel()
            timer = nil
            guard playing, engine?.isRunning == true else { return }
            since = .now()
            guard let first = sounds.first, !first.loops else { return }
            let item = DispatchWorkItem { [weak self] in self?.finish(first) }
            timer = item
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, end - played), execute: item)
        }
    }
    private func finish(_ sound: Sound) {
        change {
            guard $0.sounds.first === sound, $0.playing, $0.played >= $0.end else { return }
            $0.sounds.removeFirst()
            // The next one follows without a gap, even if this timer came late.
            let now = $0.played
            $0.played = $0.end
            $0.begin()
            $0.played = now
            Self.calls.async(execute: sound.done)
        }
    }
}
