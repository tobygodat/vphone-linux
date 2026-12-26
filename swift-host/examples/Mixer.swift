import SwiftUI

@main
struct Mixer: App {
    var body: some Scene {
        WindowGroup { MixingDesk() }
    }
}

struct Channel: Identifiable {
    let id: Int
    let name: String
}

struct MixingDesk: View {
    private let channels = ["Vocals", "Bass", "Keys", "Guitar", "Drums", "Room"]
        .enumerated().map { Channel(id: $0.offset, name: $0.element) }
    @State private var edits = 0
    @State private var reversed = false
    @State private var locked = false

    var body: some View {
        NavigationView {
            List(reversed ? Array(channels.reversed()) : channels) { channel in
                Strip(channel: channel, muted: channel.id == 5) { edits += 1 }
                    .disabled(locked)
            }
            .navigationTitle("Sound check")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    Text("Edits: \(edits)").fontWeight(.black)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button("Reverse") { reversed.toggle() }
                    Button(locked ? "Unlock" : "Lock") { locked.toggle() }
                }
            }
        }
        .padding()
    }
}

struct Strip: View {
    let channel: Channel
    @State var muted: Bool
    let edited: () -> Void

    var body: some View {
        HStack {
            Image(systemName: muted ? "speaker.slash" : "speaker.wave.2")
            Text(channel.name)
            Spacer()
        }
        .onTapGesture {
            muted.toggle()
            edited()
        }
        .accessibilityIdentifier("channel-\(channel.id)")
    }
}
