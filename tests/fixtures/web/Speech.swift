import AVFoundation
import LinkPresentation
import SwiftUI

final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var heard: [String] = []
    let voice = AVSpeechSynthesizer()

    override init() {
        super.init()
        voice.delegate = self
    }

    func say(_ text: String, rate: Float = AVSpeechUtteranceMaximumSpeechRate) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) { heard.append("start \(utterance.speechString)") }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { heard.append("end \(utterance.speechString)") }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { heard.append("cancel \(utterance.speechString)") }
}

struct Card: UIViewRepresentable {
    func makeUIView(context: Context) -> LPLinkView {
        let link = LPLinkMetadata()
        link.title = "A saved page"
        link.originalURL = URL(string: "https://www.example.com/page")
        let data = try? NSKeyedArchiver.archivedData(withRootObject: link, requiringSecureCoding: true)
        let read = data.flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: LPLinkMetadata.self, from: $0) }
        return LPLinkView(metadata: read ?? LPLinkMetadata())
    }
    func updateUIView(_ view: LPLinkView, context: Context) {}
}

@main struct SpeechApp: App {
    @StateObject private var speaker = Speaker()

    var body: some Scene {
        WindowGroup {
            VStack {
                Card().frame(width: 300, height: 70)
                Button("Say") {
                    speaker.say("one")
                    speaker.say("two")
                }
                Button("Stop") {
                    speaker.heard = []
                    speaker.say(String(repeating: "long ", count: 100), rate: 0.1)
                    speaker.voice.stopSpeaking(at: .immediate)
                    speaker.heard.append(speaker.voice.isSpeaking ? "speaking" : "silent")
                }
                Text(speaker.heard.map { $0.prefix(11) }.joined(separator: ", "))
            }
        }
    }
}
