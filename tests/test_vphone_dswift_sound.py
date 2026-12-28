"""Check apps that play sounds and films or speak, on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support

NAMES = {"AVFAudio", "AudioToolbox", "CoreMedia", "AVFoundation", "AVKit", "Speech"}


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, modules in (("// AVKit", set()), ("import CoreMedia", {"CoreMedia"}), ("import AudioToolbox", {"AVFAudio", "AudioToolbox"}),
                                  ("import AVFoundation", NAMES - {"AVKit", "Speech"}), ("import AVKit", NAMES - {"Speech"}), ("import Speech", NAMES - {"AVKit"})):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual(set(Support([path]).modules) & NAMES, modules, line)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        cls.base = Path(temp.name)

    def run_app(self, source, steps):
        work = Path(tempfile.mkdtemp(dir=self.base))
        (work / "Root.swift").write_text(source)
        (work / "check.json").write_text(json.dumps({"check": steps}))
        result = subprocess.run(
            [ROOT / "vphone", "swift", "Root.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
            cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(self.base / "cache")), capture_output=True, text=True, timeout=300)
        self.output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, self.output)
        return (work / "out/swift-host/0001/app.log").read_text().splitlines()

    def test_sounds_and_speech_end_in_silence(self):
        log = self.run_app("""import SwiftUI
import AVFoundation
func sound(_ samples: UInt32) -> Data {
    func little(_ value: UInt32) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
    return Data("RIFF".utf8 + little(36 + samples) + "WAVEfmt ".utf8 + little(16) + [1, 0, 1, 0] + little(8000) + little(8000) + [1, 0, 8, 0] + "data".utf8 + little(samples)) + Data(count: Int(samples))
}
final class Model: NSObject, ObservableObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    @Published var state = "quiet"
    private var player: AVAudioPlayer?
    private let voice = AVSpeechSynthesizer()
    func play() {
        try! AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try! AVAudioSession.sharedInstance().setActive(true)
        player = try! AVAudioPlayer(data: sound(1600))
        player?.delegate = self
        player?.play()
        print(player!.duration, player!.isPlaying)
        state = "playing"
        AudioServicesPlaySystemSound(1104)
        do { _ = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: "/none.mp3")) } catch { print((error as NSError).code) }
    }
    func speak() {
        voice.delegate = self
        let words = AVSpeechUtterance(string: "Hey")
        words.voice = AVSpeechSynthesisVoice(language: "en-US")
        words.rate = AVSpeechUtteranceDefaultSpeechRate
        voice.speak(words)
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { state = "played" }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { print("starts", utterance.speechString) }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { state = "spoke" }
}
struct Root: View {
    @StateObject private var model = Model()
    @State private var mic = "unasked"
    var body: some View { VStack {
        Text(model.state)
        Text(mic)
        Button("Play") { model.play() }
        Button("Speak") { model.speak() }
        Button("Record") { AVAudioApplication.requestRecordPermission { allowed in DispatchQueue.main.async { mic = allowed ? "allowed" : "refused" } } }
    } }
}""", [["tap", "Play"], ["expect", "playing"], ["eventually", "played", "10000"], ["tap", "Speak"], ["eventually", "spoke", "10000"], ["tap", "Record"], ["eventually", "refused", "10000"]])
        self.assertEqual(log, ["0.2 true", "2003334207", "starts Hey"])
        for line in ("AVAudioPlayer: nothing is heard", "AVSpeechSynthesizer: nothing is heard, and how long it takes is a guess",
                     "AudioServicesPlaySystemSound: nothing is heard or felt", "AVAudioApplication.requestRecordPermission: there is no microphone"):
            self.assertIn("Not real: " + line, self.output)

    def test_an_audio_engine_plays_in_silence(self):
        log = self.run_app("""import SwiftUI
import AVFoundation
final class Sounds: @unchecked Sendable {
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
    func buffer(_ frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for frame in 0 ..< Int(frames) { buffer.floatChannelData![0][frame] = Float(frame % 4) / 4 }
        return buffer
    }
    func play(_ done: @escaping @Sendable (String) -> Void) {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        print(engine.outputConnectionPoints(for: player, outputBus: 0).first!.node === engine.mainMixerNode, engine.mainMixerNode.nextAvailableInputBus)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: engine.inputNode.outputFormat(forBus: 0)) { _, _ in print("heard") }
        let started = Date()
        player.scheduleBuffer(buffer(1600)) { print("first", Date().timeIntervalSince(started) >= 0.2, Thread.isMainThread) }
        player.scheduleBuffer(buffer(800), completionCallbackType: .dataPlayedBack) { print("second", Date().timeIntervalSince(started) >= 0.3, $0 == .dataPlayedBack); done("played") }
        try! engine.start()
        player.play()
        print(engine.isRunning, player.isPlaying)
    }
    func loop(_ done: @escaping @Sendable (String) -> Void) {
        player.scheduleBuffer(buffer(8), at: nil, options: .loops) { done("stopped") }
    }
    func samples() {
        let input = buffer(8), wanted = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 2, interleaved: true)!
        let converter = AVAudioConverter(from: format, to: wanted)!
        let output = AVAudioPCMBuffer(pcmFormat: wanted, frameCapacity: 32)!
        var given = false, error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : input
        }
        print(status, output.frameLength, (0 ..< 8).map { output.int16ChannelData![0][$0] })
        var packed = AudioStreamBasicDescription()
        (packed.mSampleRate, packed.mFormatID, packed.mChannelsPerFrame) = (8000, kAudioFormatMPEG4AAC, 1)
        print(AVAudioConverter(from: format, to: AVAudioFormat(streamDescription: &packed)!) == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("a.wav")
        let file = try! AVAudioFile(forWriting: url, settings: format.settings)
        try! file.write(from: input)
        try! file.write(from: input)
        let again = try! AVAudioFile(forReading: url), read = AVAudioPCMBuffer(pcmFormat: again.processingFormat, frameCapacity: 32)!
        again.framePosition = 5
        try! again.read(into: read)
        print(again.length, again.processingFormat == format, read.frameLength, read.floatChannelData![0][0], try! AVAudioPlayer(contentsOf: url).duration)
    }
}
struct Root: View {
    @State private var state = "quiet"
    private static let sounds = Sounds()
    private func show(_ text: String) { DispatchQueue.main.async { state = text } }
    var body: some View { VStack {
        Text(state)
        Button("Play") { Self.sounds.play { text in show(text) } }
        Button("Loop") { Self.sounds.loop { text in show(text) }; state = "looping" }
        Button("Stop") { Self.sounds.player.stop() }
        Button("Samples") { Self.sounds.samples() }
    } }
}""", [["tap", "Play"], ["eventually", "played", "10000"], ["tap", "Loop"], ["expect", "looping"], ["tap", "Stop"], ["eventually", "stopped", "10000"], ["tap", "Samples"]])
        self.assertEqual(log, ["true 1", "true true", "first true false", "second true true", "inputRanDry 16 [0, 0, 4096, 4096, 8192, 8192, 12288, 12288]",
                               "true", "16 true 11 0.25 0.002"])
        for line in ("AVAudioEngine: nothing is heard", "AVAudioInputNode.installTap: there is no microphone, so the tap is never called",
                     "AVAudioConverter: there is no AAC or other packed sound, so the app gets nil"):
            self.assertIn("Not real: " + line, self.output)

    def test_speech_recognition_is_refused(self):
        log = self.run_app("""import SwiftUI
import Speech
struct Root: View {
    @State private var state = "quiet"
    @State private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audio = AVAudioEngine()
    private func start(_ note: String) -> SFSpeechRecognitionTask {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        audio.inputNode.installTap(onBus: 0, bufferSize: 1024, format: audio.inputNode.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
        return recognizer!.recognitionTask(with: request) { result, error in
            print(note, result?.bestTranscription.formattedString ?? "no words", error!.localizedDescription)
            state = "failed"
        }
    }
    var body: some View { VStack {
        Text(state)
        Button("Ask") {
            print(SFSpeechRecognizer.authorizationStatus() == .notDetermined, recognizer!.isAvailable)
            if let standard = SFSpeechRecognizer(), standard.isAvailable { print("available") }
            SFSpeechRecognizer.requestAuthorization { status in DispatchQueue.main.async { state = status == .denied ? "refused" : "allowed" } }
        }
        Button("Listen") {
            start("cancelled").cancel()
            task = start("kept")
        }
    } }
}""", [["tap", "Ask"], ["eventually", "refused", "10000"], ["tap", "Listen"], ["eventually", "failed", "10000"]])
        self.assertEqual(log, ["true false", "kept no words User denied access to speech recognition"])
        for line in ("SFSpeechRecognizer.requestAuthorization: speech recognition is refused", "SFSpeechRecognizer.recognitionTask: nothing is recognized, and the task fails"):
            self.assertIn("Not real: " + line, self.output)

    def test_there_is_no_camera(self):
        log = self.run_app("""import SwiftUI
import AVFoundation
final class Scanner: UIViewController, @preconcurrency AVCaptureMetadataOutputObjectsDelegate, AVCapturePhotoCaptureDelegate {
    private let session = AVCaptureSession()
    override func viewDidLoad() {
        super.viewDidLoad()
        if let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) { session.addOutput(output) }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr, .ean13]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        view.layer.addSublayer(layer)
        session.startRunning()
        print(session.inputs.count, session.outputs.count, session.isRunning, output.availableMetadataObjectTypes.isEmpty)
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        if let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject { print(code.stringValue ?? "", code.type == .qr) }
    }
}
struct Camera: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Scanner { Scanner() }
    func updateUIViewController(_ controller: Scanner, context: Context) {}
}
struct Root: View {
    @State private var state = "unasked"
    var body: some View { VStack {
        Text(state)
        Camera().frame(width: 100, height: 100)
        Button("Ask") {
            print(AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined)
            AVCaptureDevice.requestAccess(for: .video) { granted in
                let status = AVCaptureDevice.authorizationStatus(for: .video), sound = AVCaptureDevice.authorizationStatus(for: .audio)
                DispatchQueue.main.async { state = "\\(granted) \\(status == .denied) \\(sound == .notDetermined)" }
            }
        }
    } }
}""", [["expect", "unasked"], ["tap", "Ask"], ["eventually", "false true true", "10000"]])
        self.assertEqual(log, ["0 1 true true", "true"])
        for line in ("AVCaptureDevice.default: there is no camera or microphone", "AVCaptureDevice.requestAccess: the camera and the microphone are refused",
                     "AVCaptureSession: there is no camera, so no picture or code ever comes"):
            self.assertIn("Not real: " + line, self.output)

    def test_code_for_a_camera_finds_none(self):
        log = self.run_app("""import SwiftUI
import AVFoundation
final class Camera: NSObject, AVCaptureFileOutputRecordingDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession(), movie = AVCaptureMovieFileOutput(), photo = AVCapturePhotoOutput()
    func find() -> AVCaptureDevice? {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInTripleCamera, .builtInDualWideCamera, .external], mediaType: .video, position: .back).devices.first
    }
    func adjust(_ device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        let format = device.activeFormat, size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        if let range = device.formats.first(where: { $0.videoFieldOfView > 0 })?.videoSupportedFrameRateRanges.first, size.width > 0 { device.activeVideoMinFrameDuration = range.minFrameDuration }
        if device.isFocusModeSupported(.autoFocus), device.isFocusPointOfInterestSupported { (device.focusMode, device.focusPointOfInterest) = (.autoFocus, .zero) }
        if device.isExposureModeSupported(.custom) { device.setExposureModeCustom(duration: format.minExposureDuration, iso: format.minISO, completionHandler: nil) }
        device.setExposureTargetBias(max(device.minExposureTargetBias, 0))
        if device.isLockingFocusWithCustomLensPositionSupported { device.setFocusModeLocked(lensPosition: device.lensPosition) }
        if device.hasTorch, device.isTorchAvailable { try device.setTorchModeOn(level: 1) }
        device.ramp(toVideoZoomFactor: min(2, device.maxAvailableVideoZoomFactor), withRate: 2)
        if device.minimumFocusDistance != -1, device.deviceType == .external { device.videoZoomFactor = 1 }
    }
    func turn(_ connection: AVCaptureConnection, _ device: AVCaptureDevice, _ layer: AVCaptureVideoPreviewLayer) {
        let angle = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer).videoRotationAngleForHorizonLevelCapture
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .cinematic }
        if connection.isVideoMirroringSupported { (connection.automaticallyAdjustsVideoMirroring, connection.isVideoMirrored) = (false, true) }
    }
    func shoot() {
        let settings = photo.availablePhotoCodecTypes.contains(.hevc) ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
        photo.maxPhotoQualityPrioritization = .quality
        settings.photoQualityPrioritization = .quality
        print(settings.uniqueID < AVCapturePhotoSettings(from: settings).uniqueID, settings.format == nil, photo.supportedFlashModes.isEmpty)
    }
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: (any Error)?) {}
    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) { print(resolvedSettings.uniqueID) }
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) { print(photo.resolvedSettings.uniqueID) }
}
struct Root: View {
    private let camera = Camera()
    var body: some View {
        Button("Look") {
            print(camera.find() == nil, AVCaptureDevice(uniqueID: "a") == nil, camera.movie.isRecording, camera.movie.connection(with: .video) == nil)
            camera.shoot()
            let layer = AVCaptureVideoPreviewLayer(session: camera.session)
            layer.frame = CGRect(x: 0, y: 0, width: 100, height: 200)
            NotificationCenter.default.post(name: AVCaptureSession.wasInterruptedNotification, object: camera.session, userInfo: [AVCaptureSessionInterruptionReasonKey: 1])
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.wasInterruptedNotification)) { note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int).flatMap(AVCaptureSession.InterruptionReason.init)
            print(reason == .videoDeviceNotAvailableInBackground)
        }
    }
}""", [["tap", "Look"], ["expect", "Look"]])
        self.assertEqual(log, ["true true false true", "true true true", "true"])
        self.assertIn("Not real: AVCaptureDevice.DiscoverySession: there is no camera or microphone", self.output)

    def test_a_film_from_the_web_waits(self):
        log = self.run_app("""import SwiftUI
import AVKit
struct Root: View {
    @State private var player = AVPlayer(url: URL(string: "https://a.example/film.mp4")!)
    var body: some View { VStack {
        VideoPlayer(player: player) { Text("Over it") }.frame(height: 200)
        Button("Play") {
            player.play()
            player.seek(to: CMTime(value: 1, timescale: 4) + CMTimeMake(value: 1, timescale: 1))
            print(player.timeControlStatus, CMTimeGetSeconds(player.currentTime()), player.currentItem!.duration.isIndefinite)
        }
    } }
}""", [["expect", "Over it"], ["tap", "Play"]])
        self.assertEqual(log, ["waitingToPlayAtSpecifiedRate 1.25 true"])
        self.assertIn("Not real: VideoPlayer: a black area without a picture or controls", self.output)


if __name__ == "__main__":
    unittest.main()
