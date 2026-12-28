@_exported import UIKit
@_spi(Resources) import SwiftUI

// The names of Lottie (https://github.com/airbnb/lottie-ios) that apps use most. None of the package's code is here.
// A view takes the room of its animation and draws nothing.

/// What the host reads of an animation file: its size and its length.
public final class LottieAnimation: Sendable, Decodable {
    public typealias TimeInterval = Double
    let width: Double, height: Double
    public let startFrame: Double, endFrame: Double, framerate: Double
    private enum CodingKeys: String, CodingKey { case width = "w", height = "h", startFrame = "ip", endFrame = "op", framerate = "fr" }

    public var size: CGSize { CGSize(width: width, height: height) }
    public var bounds: CGRect { CGRect(origin: .zero, size: size) }
    public var duration: TimeInterval { framerate > 0 ? (endFrame - startFrame) / framerate : 0 }

    /// Nil if the app has no such file, or if the file is not an animation.
    public static func named(_ name: String, bundle: Bundle = .main, subdirectory: String? = nil) -> LottieAnimation? {
        let name = name.hasSuffix(".json") ? String(name.dropLast(5)) : name
        guard let url = bundle.url(forResource: name, withExtension: "json", subdirectory: subdirectory) else { return nil }
        return try? from(data: Data(contentsOf: url))
    }
    public static func filepath(_ path: String) -> LottieAnimation? {
        try? from(data: Data(contentsOf: URL(fileURLWithPath: path)))
    }
    public static func from(data: Data) throws -> LottieAnimation { try JSONDecoder().decode(LottieAnimation.self, from: data) }
}

extension Animation {
    /// Lottie 3 calls its type Animation too. Both names are seen at once only here, so other uses still mean SwiftUI's.
    public static func named(_ name: String, bundle: Bundle = .main, subdirectory: String? = nil) -> LottieAnimation? {
        LottieAnimation.named(name, bundle: bundle, subdirectory: subdirectory)
    }
}

public enum LottieLoopMode: Hashable, Sendable {
    case playOnce, loop, autoReverse, `repeat`(Float), repeatBackwards(Float)
}
public enum LottieBackgroundBehavior: Sendable {
    case stop, pause, pauseAndRestore, forceFinish, continuePlaying
}
public typealias LottieCompletionBlock = (Bool) -> Void
public typealias AnimationProgressTime = CGFloat
public typealias AnimationView = LottieAnimationView

open class LottieAnimationView: UIView {
    open var animation: LottieAnimation? {
        didSet {
            isAnimationPlaying = false
            invalidateIntrinsicContentSize()
        }
    }
    open var loopMode = LottieLoopMode.playOnce
    open var animationSpeed: CGFloat = 1
    open var backgroundBehavior = LottieBackgroundBehavior.pause
    open private(set) var isAnimationPlaying = false
    open var currentProgress: AnimationProgressTime = 0

    public init(animation: LottieAnimation?) {
        self.animation = animation
        super.init(frame: .zero)
    }
    public override init(frame: CGRect) { super.init(frame: frame) }
    public convenience init(name: String, bundle: Bundle = .main) { self.init(animation: .named(name, bundle: bundle)) }
    public convenience init(filePath: String) { self.init(animation: .filepath(filePath)) }
    /// Reads a file. An animation from the network is never loaded, and `closure` gets the error.
    public convenience init(url: URL, closure: @escaping (Error?) -> Void) {
        self.init(animation: url.isFileURL ? .filepath(url.path) : nil)
        if !url.isFileURL { SideEffects.reached("LottieAnimationView(url:)", "the host does not download Lottie animations") }
        let error = animation == nil ? URLError(url.isFileURL ? .cannotDecodeContentData : .notConnectedToInternet) : nil
        DispatchQueue.main.async { closure(error) }
    }
    public required init?(coder: NSCoder) { nil }

    open override var intrinsicContentSize: CGSize {
        animation?.size ?? CGSize(width: Self.noIntrinsicMetric, height: Self.noIntrinsicMetric)
    }

    /// An animation that ends does so at once, so that an app which waits for it goes on. A check sees that with `eventually`. One that loops never ends.
    open func play(completion: LottieCompletionBlock? = nil) {
        SideEffects.reached("LottieAnimationView", "its room stays empty, because the host does not draw Lottie animations")
        guard animation != nil else { return }
        switch loopMode {
        case .loop, .autoReverse: isAnimationPlaying = true
        case .playOnce, .repeat, .repeatBackwards:
            currentProgress = 1
            if let completion { DispatchQueue.main.async { completion(true) } }
        }
    }
    open func play(fromProgress: AnimationProgressTime? = nil, toProgress: AnimationProgressTime, loopMode: LottieLoopMode? = nil,
                   completion: LottieCompletionBlock? = nil) {
        if let loopMode { self.loopMode = loopMode }
        play(completion: completion)
        if animation != nil { currentProgress = isAnimationPlaying ? fromProgress ?? currentProgress : toProgress }
    }
    open func pause() { isAnimationPlaying = false }
    open func stop() { (isAnimationPlaying, currentProgress) = (false, 0) }
}
