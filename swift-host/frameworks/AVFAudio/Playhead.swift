import Foundation
@_spi(Resources) import SwiftUI

/// Says once that an app reached something that has nothing real behind it. Apps may ask from any thread.
@_spi(Resources) public func _reached(_ call: String, _ note: String) {
    guard Thread.isMainThread else { return DispatchQueue.main.async { SideEffects.reached(call, note) } }
    MainActor.assumeIsolated { SideEffects.reached(call, note) }
}

/// Moves through a sound or a film in real time, without playing it.
@_spi(Resources) public final class _Playhead: @unchecked Sendable {
    /// Nil if the host can't read it. Then the end never comes.
    public let duration: Double?
    /// How many more times it starts again. Negative for no end.
    public var loops = 0
    public var ended: () -> Void = {}
    public private(set) var rate: Double = 0
    private var from = 0.0, since = DispatchTime.now()
    private var end: DispatchWorkItem?

    public init(duration: Double?) { self.duration = duration }
    deinit { end?.cancel() }

    public var time: Double {
        guard rate != 0, let duration else { return from }
        let now = from + Double(DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1e9 * rate
        return min(max(now, 0), duration)
    }

    public func move(to time: Double? = nil, rate: Double? = nil) {
        (from, since) = (time.map { min(max($0, 0), duration ?? $0) } ?? self.time, .now())
        self.rate = rate ?? self.rate
        end?.cancel()
        guard self.rate > 0, let duration else { return }
        let item = DispatchWorkItem { [weak self] in self?.finish() }
        end = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (duration - from) / self.rate, execute: item)
    }

    private func finish() {
        // An empty sound would start again forever without a pause.
        if loops != 0, let duration, duration > 0 {
            loops -= loops > 0 ? 1 : 0
            return move(to: 0)
        }
        move(to: duration, rate: 0)
        ended()
    }

    /// The length that a WAV, MP4 or M4A file gives in its header, in seconds.
    public static func length(of data: Data) -> Double? {
        let bytes = [UInt8](data)
        func number(_ at: Int, _ count: Int, little: Bool = false) -> Double? {
            guard at >= 0, at + count <= bytes.count else { return nil }
            let part = bytes[at ..< at + count]
            return (little ? Array(part.reversed()) : Array(part)).reduce(0) { $0 * 256 + Double($1) }
        }
        func name(_ at: Int) -> String { at >= 0 && at + 4 <= bytes.count ? String(decoding: bytes[at ..< at + 4], as: UTF8.self) : "" }
        if name(0) == "RIFF", name(8) == "WAVE" {
            var at = 12, perSecond: Double?
            while let size = number(at + 4, 4, little: true) {
                if name(at) == "fmt " { perSecond = number(at + 16, 4, little: true) }
                if name(at) == "data", let perSecond, perSecond > 0 { return min(size, Double(bytes.count - at - 8)) / perSecond }
                at += 8 + Int(size) + Int(size) % 2
            }
            return nil
        }
        /// Boxes hold a size, a name and their content.
        func box(_ wanted: String, _ range: Range<Int>) -> Range<Int>? {
            var at = range.lowerBound
            while at + 8 <= range.upperBound, var size = number(at, 4) {
                var head = 8
                if size == 1, let long = number(at + 8, 8) { (size, head) = (long, 16) }
                if size == 0 { size = Double(range.upperBound - at) }
                guard size >= Double(head), size <= Double(range.upperBound - at) else { return nil }
                if name(at + 4) == wanted { return at + head ..< at + Int(size) }
                at += Int(size)
            }
            return nil
        }
        guard name(4) == "ftyp", let film = box("moov", 0 ..< bytes.count), let header = box("mvhd", film) else { return nil }
        let long = bytes[header.lowerBound] == 1, at = header.lowerBound + (long ? 20 : 12)
        guard let scale = number(at, 4), scale > 0, let length = number(at + 4, long ? 8 : 4) else { return nil }
        return length / scale
    }
}
