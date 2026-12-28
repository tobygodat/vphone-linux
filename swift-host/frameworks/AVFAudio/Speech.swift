@_exported import Foundation

public let AVSpeechUtteranceMinimumSpeechRate: Float = 0
public let AVSpeechUtteranceDefaultSpeechRate: Float = 0.5
public let AVSpeechUtteranceMaximumSpeechRate: Float = 1

public enum AVSpeechBoundary: Int, Sendable { case immediate, word }
public enum AVSpeechSynthesisVoiceQuality: Int, Sendable { case `default` = 1, enhanced, premium }
public enum AVSpeechSynthesisVoiceGender: Int, Sendable { case unspecified, male, female }

/// A voice is only a language here.
open class AVSpeechSynthesisVoice: NSObject, @unchecked Sendable {
    public let language: String
    public init?(language code: String?) { language = code ?? Self.currentLanguageCode() }
    public init?(identifier: String) { return nil }
    open var identifier: String { "vphone.voice.\(language)" }
    open var name: String { language }
    open var quality: AVSpeechSynthesisVoiceQuality { .default }
    open var gender: AVSpeechSynthesisVoiceGender { .unspecified }
    open class func currentLanguageCode() -> String { Locale.preferredLanguages.first ?? "en-US" }
    open class func speechVoices() -> [AVSpeechSynthesisVoice] {
        _reached("AVSpeechSynthesisVoice", "there are no voices")
        return []
    }
}

open class AVSpeechUtterance: NSObject, @unchecked Sendable {
    public let speechString: String
    public let attributedSpeechString: NSAttributedString
    open var voice: AVSpeechSynthesisVoice?
    open var rate = AVSpeechUtteranceDefaultSpeechRate
    open var pitchMultiplier: Float = 1
    open var volume: Float = 1
    open var prefersAssistiveTechnologySettings = false
    open var preUtteranceDelay: TimeInterval = 0
    open var postUtteranceDelay: TimeInterval = 0
    public init(string: String) { (speechString, attributedSpeechString) = (string, NSAttributedString(string: string)) }
    public init(attributedString: NSAttributedString) { (speechString, attributedSpeechString) = (attributedString.string, attributedString) }
}

public protocol AVSpeechSynthesizerDelegate: NSObjectProtocol {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance)
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance)
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance)
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance)
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance)
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance)
}

extension AVSpeechSynthesizerDelegate {
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {}
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {}
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {}
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {}
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {}
    public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {}
}

/// Speaks in silence: each utterance starts, and finishes after about the time it would take to say. The app never hears of single words.
open class AVSpeechSynthesizer: NSObject, @unchecked Sendable {
    public static let availableVoicesDidChangeNotification = Notification.Name("AVSpeechSynthesisAvailableVoicesDidChangeNotification")
    open weak var delegate: (any AVSpeechSynthesizerDelegate)?
    open private(set) var isPaused = false
    open var isSpeaking: Bool { !queue.isEmpty }
    open var usesApplicationAudioSession = true
    open var mixToTelephonyUplink = false
    private var queue: [AVSpeechUtterance] = []
    private var started = false
    private var left: TimeInterval = 0, since = DispatchTime.now()
    private var end: DispatchWorkItem?

    public override init() { super.init() }

    open func speak(_ utterance: AVSpeechUtterance) {
        _reached("AVSpeechSynthesizer", "nothing is heard, and how long it takes is a guess")
        queue.append(utterance)
        if queue.count == 1 { next() }
    }

    @discardableResult open func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard isSpeaking else { return false }
        end?.cancel()
        let stopped = queue
        (queue, started, isPaused) = ([], false, false)
        for utterance in stopped { delegate?.speechSynthesizer(self, didCancel: utterance) }
        return true
    }

    @discardableResult open func pauseSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard let utterance = queue.first, !isPaused else { return false }
        end?.cancel()
        isPaused = true
        if started {
            left -= Double(DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1e9
            delegate?.speechSynthesizer(self, didPause: utterance)
        }
        return true
    }

    @discardableResult open func continueSpeaking() -> Bool {
        guard let utterance = queue.first, isPaused else { return false }
        isPaused = false
        if started {
            delegate?.speechSynthesizer(self, didContinue: utterance)
            wait()
        } else {
            next()
        }
        return true
    }

    private func next() {
        guard let utterance = queue.first, !isPaused else { return }
        after(utterance.preUtteranceDelay) {
            self.started = true
            // Around 15 characters a second at the default rate.
            self.left = Double(utterance.speechString.count) / 15 * Double(0.5 / max(0.1, utterance.rate)) + utterance.postUtteranceDelay
            self.delegate?.speechSynthesizer(self, didStart: utterance)
            if self.started, !self.isPaused, self.queue.first === utterance { self.wait() }
        }
    }

    private func wait() {
        since = .now()
        after(max(0, left)) {
            let utterance = self.queue.removeFirst()
            self.started = false
            self.delegate?.speechSynthesizer(self, didFinish: utterance)
            if self.end?.isCancelled == false, !self.started { self.next() }
        }
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        let item = DispatchWorkItem(block: work)
        end = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
}
