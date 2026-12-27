import CoreData
import HealthKit
import Prices
import SwiftUI

#if os(iOS)
let platform = "iOS code"
#else
let platform = "other code"
#endif

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
}

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: scene)
        window?.rootViewController = UIHostingController(rootView: ContentView().environment(\.managedObjectContext, store.viewContext))
        window?.makeKeyAndVisible()
    }
}

let store: NSPersistentContainer = {
    let container = NSPersistentContainer(name: "Shop")
    container.loadPersistentStores { _, error in if let error { fatalError("\(error)") } }
    return container
}()

extension Notification.Name { static let ordered = Notification.Name("ordered") }

final class Counter: NSObject, ObservableObject {
    @Published var count = 0
    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(add(_:)), name: .ordered, object: nil)
    }
    @objc private func add(_ note: Notification) { count += note.object as? Int ?? 0 }
}

struct ContentView: View {
    @StateObject private var counter = Counter()

    var body: some View {
        TabView {
            NavigationView { OrderList(counter: counter) }.tabItem { Label("Orders", systemImage: "cart") }
            VStack {
                Text("greeting")
                Text(platform)
                Text(Prices.total(3))
            }
            .tabItem { Label("About", systemImage: "info.circle") }
        }
        .accentColor(Color("Brand"))
    }
}

struct OrderList: View {
    @ObservedObject var counter: Counter
    @Environment(\.managedObjectContext) private var context
    @FetchRequest(sortDescriptors: [NSSortDescriptor(keyPath: \Order.name, ascending: true)]) private var orders: FetchedResults<Order>

    var body: some View {
        List {
            Text("\(counter.count) ordered")
            Text(String(localized: "\(counter.count) ordered"))
            ForEach(orders) { order in Text("\(order.name ?? "") costs \(order.price?.stringValue ?? "nothing")") }
                .onDelete { $0.map { orders[$0] }.forEach(context.delete) }
        }
        .navigationTitle("Orders")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { EditButton() }
            ToolbarItem(placement: .navigationBarTrailing) { Button("Order tea", action: add) }
        }
    }

    private func add() {
        let order = Order(context: context)
        order.name = "Tea"
        order.price = NSDecimalNumber(string: "2.5")
        try? context.save()
        NotificationCenter.default.post(name: .ordered, object: 1)
    }
}
