@_exported import AVFoundation
@_spi(Resources) import AVFAudio

public enum SFSpeechRecognizerAuthorizationStatus: Int, Sendable { case notDetermined, denied, restricted, authorized }
public enum SFSpeechRecognitionTaskHint: Int, Sendable { case unspecified, dictation, search, confirmation }
public enum SFSpeechRecognitionTaskState: Int, Sendable { case starting, running, finishing, canceling, completed }

public protocol SFSpeechRecognizerDelegate: NSObjectProtocol {
    func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool)
}
extension SFSpeechRecognizerDelegate {
    public func speechRecognizer(_ speechRecognizer: SFSpeechRecognizer, availabilityDidChange available: Bool) {}
}

/// Refuses speech recognition, as if the person had tapped Don't Allow.
/// Not an NSObject here, because Swift on Linux lets none have an `init?()`.
open class SFSpeechRecognizer: @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var status = SFSpeechRecognizerAuthorizationStatus.notDetermined

    public let locale: Locale
    open weak var delegate: (any SFSpeechRecognizerDelegate)?
    open var defaultTaskHint = SFSpeechRecognitionTaskHint.unspecified
    open var queue = OperationQueue.main
    open var supportsOnDeviceRecognition: Bool { false }
    open var isAvailable: Bool { false }

    public convenience init?() { self.init(locale: Locale.current) }
    public init?(locale: Locale) { self.locale = locale }

    open class func supportedLocales() -> Set<Locale> { [Locale(identifier: "en-US")] }
    open class func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus { lock.withLock { status } }
    open class func requestAuthorization(_ handler: @escaping @Sendable (SFSpeechRecognizerAuthorizationStatus) -> Void) {
        _reached("SFSpeechRecognizer.requestAuthorization", "speech recognition is refused")
        // iOS answers away from the main thread, too.
        DispatchQueue.global().async {
            lock.withLock { status = .denied }
            handler(.denied)
        }
    }

    open func recognitionTask(with request: SFSpeechRecognitionRequest,
                              resultHandler: @escaping (SFSpeechRecognitionResult?, (any Error)?) -> Void) -> SFSpeechRecognitionTask {
        begin { resultHandler(nil, $0.error) }
    }
    open func recognitionTask(with request: SFSpeechRecognitionRequest, delegate: any SFSpeechRecognitionTaskDelegate) -> SFSpeechRecognitionTask {
        begin { [weak delegate] in delegate?.speechRecognitionTask($0, didFinishSuccessfully: false) }
    }
    private func begin(_ failed: @escaping (SFSpeechRecognitionTask) -> Void) -> SFSpeechRecognitionTask {
        _reached("SFSpeechRecognizer.recognitionTask", "nothing is recognized, and the task fails")
        let task = SFSpeechRecognitionTask()
        nonisolated(unsafe) let failed = failed
        queue.addOperation {
            if task.fail() { failed(task) }
        }
        return task
    }
}

public protocol SFSpeechRecognitionTaskDelegate: NSObjectProtocol {
    func speechRecognitionDidDetectSpeech(_ task: SFSpeechRecognitionTask)
    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didHypothesizeTranscription transcription: SFTranscription)
    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition recognitionResult: SFSpeechRecognitionResult)
    func speechRecognitionTaskFinishedReadingAudio(_ task: SFSpeechRecognitionTask)
    func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask)
    func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool)
}
extension SFSpeechRecognitionTaskDelegate {
    public func speechRecognitionDidDetectSpeech(_ task: SFSpeechRecognitionTask) {}
    public func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didHypothesizeTranscription transcription: SFTranscription) {}
    public func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishRecognition recognitionResult: SFSpeechRecognitionResult) {}
    public func speechRecognitionTaskFinishedReadingAudio(_ task: SFSpeechRecognitionTask) {}
    public func speechRecognitionTaskWasCancelled(_ task: SFSpeechRecognitionTask) {}
    public func speechRecognitionTask(_ task: SFSpeechRecognitionTask, didFinishSuccessfully successfully: Bool) {}
}

/// Fails soon after it starts, unless the app cancels it first.
open class SFSpeechRecognitionTask: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var now = SFSpeechRecognitionTaskState.starting, cancelled = false, failure: (any Error)?
    override init() {}
    open var state: SFSpeechRecognitionTaskState { lock.withLock { now } }
    open var isCancelled: Bool { lock.withLock { cancelled } }
    open var isFinishing: Bool { false }
    open var error: (any Error)? { lock.withLock { failure } }
    open func finish() {}
    open func cancel() {
        lock.withLock { if now != .completed { (now, cancelled) = (.completed, true) } }
    }
    func fail() -> Bool {
        lock.withLock {
            guard now != .completed else { return false }
            now = .completed
            failure = NSError(domain: "kAFAssistantErrorDomain", code: 1700, userInfo: [NSLocalizedDescriptionKey: "User denied access to speech recognition"])
            return true
        }
    }
}

open class SFSpeechRecognitionRequest: NSObject, @unchecked Sendable {
    open var taskHint = SFSpeechRecognitionTaskHint.unspecified
    open var shouldReportPartialResults = true
    open var contextualStrings: [String] = []
    open var requiresOnDeviceRecognition = false
    open var addsPunctuation = false
    override init() {}
}
open class SFSpeechURLRecognitionRequest: SFSpeechRecognitionRequest, @unchecked Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }
}
/// Drops what an app adds.
open class SFSpeechAudioBufferRecognitionRequest: SFSpeechRecognitionRequest, @unchecked Sendable {
    public override init() {}
    open var nativeAudioFormat: AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)! }
    open func append(_ audioPCMBuffer: AVAudioPCMBuffer) {}
    open func endAudio() {}
}

/// No task makes one of these. They let the code that reads them compile.
open class SFSpeechRecognitionResult: NSObject, @unchecked Sendable {
    public let bestTranscription: SFTranscription
    public let transcriptions: [SFTranscription]
    public let isFinal: Bool
    init(_ transcription: SFTranscription) { (bestTranscription, transcriptions, isFinal) = (transcription, [transcription], true) }
}
open class SFTranscription: NSObject, @unchecked Sendable {
    public let formattedString: String
    public let segments: [SFTranscriptionSegment]
    init(_ formattedString: String, _ segments: [SFTranscriptionSegment]) { (self.formattedString, self.segments) = (formattedString, segments) }
}
open class SFTranscriptionSegment: NSObject, @unchecked Sendable {
    public let substring: String
    public let substringRange: NSRange
    public let timestamp: TimeInterval
    public let duration: TimeInterval
    public let confidence: Float
    public let alternativeSubstrings: [String]
    init(_ substring: String, _ range: NSRange) {
        (self.substring, substringRange, timestamp, duration, confidence, alternativeSubstrings) = (substring, range, 0, 0, 0, [])
    }
}
