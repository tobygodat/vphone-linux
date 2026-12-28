import Combine
import SwiftUI

@main struct TeaShop: App {
    @StateObject private var cart = Cart.shared
    var body: some Scene { WindowGroup { CartView(cart: cart) } }
}

struct CartView: View {
    @ObservedObject var cart: Cart
    var body: some View {
        VStack {
            Text("Cups: \(cart.cups)")
            Button("Add") { cart.add() }
        }
        .onAppear { cart.opened = true }
    }
}

final class Cart: ObservableObject {
    static let shared = Cart()
    @Published private(set) var cups = 0
    @Published private(set) var notice = ""
    var opened = false
    private var saving: AnyCancellable?

    init() {
        saving = $cups.dropFirst().debounce(for: .milliseconds(20), scheduler: RunLoop.main).sink { [weak self] in
            self?.notice = "Saved \($0)"
        }
    }

    func add() { cups += 1 }
    func price(of tea: String) throws -> Int {
        guard let price = Menu.prices[tea] else { throw Unknown(tea: tea) }
        return price
    }
    func fetch() async -> Int {
        try? await Task.sleep(nanoseconds: 1_000_000)
        return 3
    }
    struct Unknown: Error, Equatable { let tea: String }
}

enum Menu {
    static let prices: [String: Int] = {
        let file = Bundle.main.url(forResource: "prices", withExtension: "json")!
        return try! JSONDecoder().decode([String: Int].self, from: Data(contentsOf: file))
    }()
    #if DEBUG
    static let isDebug = true
    #else
    static let isDebug = false
    #endif
}

#Preview {
    struct Shown: View {
        @StateObject var cart = Cart()
        var body: some View { CartView(cart: cart) }
    }
    return Shown()
}
