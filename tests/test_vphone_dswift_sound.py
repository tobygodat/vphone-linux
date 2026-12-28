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

NAMES = {"AVFAudio", "AudioToolbox", "CoreMedia", "AVFoundation", "AVKit"}


class Choice(unittest.TestCase):
    def test_only_apps_that_import_them_get_them(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, modules in (("// AVKit", set()), ("import CoreMedia", {"CoreMedia"}), ("import AudioToolbox", {"AVFAudio", "AudioToolbox"}),
                                  ("import AVFoundation", NAMES - {"AVKit"}), ("import AVKit", NAMES)):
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
