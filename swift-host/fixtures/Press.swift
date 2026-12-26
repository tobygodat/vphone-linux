import SwiftUI

@main struct PressApp: App {
    var body: some Scene { WindowGroup { Press() } }
}

struct Press: View {
    @State private var title = ""
    @State private var proof = ""
    @State private var status = "Draft"

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Proof press").font(.largeTitle).bold()
            VStack(alignment: .leading, spacing: 8) {
                Text("Print status").font(.subheadline)
                Text(status).font(.title).bold()
            }
            .padding(20)
            .background(status == "Printed" ? .mint : .yellow)
            .cornerRadius(18)
            Text("Book title").bold()
            TextField("Title", text: $title)
            Button("Print proof") {
                status = "Queued"
                Task { @MainActor in
                    do {
                        try await Task.sleep(for: .milliseconds(450))
                    } catch {
                        return
                    }
                    proof = title
                    status = "Printed"
                }
            }
            .buttonStyle(.borderedProminent).tint(.green)
            .disabled(title.isEmpty || status != "Draft")
            Divider()
            Text("Last print").bold()
            VStack {
                TextField("Title", text: $proof)
            }.disabled(true)
            Button("Reset press") {
                title = ""
                proof = ""
                status = "Draft"
            }.disabled(status != "Printed")
        }
        .padding(24)
    }
}
