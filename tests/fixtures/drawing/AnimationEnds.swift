import SwiftUI

struct Box: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { Color.gray.accessibilityElement().accessibilityLabel(name) }
}

struct AnimationEnds: View {
    @State private var on = false
    @State private var shown = false
    @State private var count = 0
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 12) {
            Text("on \(on), count \(count), loaded \(loaded)")
            Button("Plain") {
                withAnimation { on.toggle() }
                print("plain after \(on)")
            }
            Button("Result") {
                let result = withAnimation(.easeInOut(duration: 0.2)) { () -> String in count += 1; return "count \(count)" }
                print("result \(result)")
            }
            Button("Completion") {
                withAnimation(.linear(duration: 0.2)) { count += 1; print("in body \(count)") } completion: { print("completed \(count)"); count += 10 }
                print("after call \(count)")
            }
            Button("Empty completion") {
                withAnimation(.linear(duration: 0.2)) {} completion: { print("completed with no change") }
                print("after empty call")
            }
            Button("No animation") { withAnimation(nil) { count += 1 }; print("nil \(count)") }
            Button("Throws") {
                struct Oops: Error {}
                do { try withAnimation(.spring()) { count += 1; throw Oops() } } catch { print("caught, count \(count)") }
            }
            Button("Transaction") {
                var transaction = Transaction(animation: .default)
                transaction.disablesAnimations = true
                withTransaction(transaction) { count += 1 }
                print("transaction \(count)")
            }
            Button("Show") { withAnimation(.easeOut(duration: 0.2)) { shown.toggle() } }
            Toggle("Bound", isOn: $on.animation(.default))
            if shown {
                Text("moved in").transition(.move(edge: .leading).combined(with: .opacity))
                    .onAppear { print("appeared") }.onDisappear { print("disappeared") }
            }
            Box("slides").frame(width: 20, height: 20).offset(x: on ? 50 : 0).animation(.default, value: on)
            Box("grows").frame(width: on ? 80 : 40, height: 20).animation(.spring(duration: 0.2), value: on)
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.2).delay(0.1)) { loaded = true } }
    }
}
