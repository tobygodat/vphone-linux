import SwiftUI
import UIKit

@main struct BarColors: App {
    init() {
        let bar = UINavigationBarAppearance()
        bar.backgroundColor = UIColor(red: 0, green: 0.2, blue: 0.4, alpha: 1)
        bar.titleTextAttributes = [.foregroundColor: UIColor(red: 1, green: 0.8, blue: 0.6, alpha: 1)]
        bar.largeTitleTextAttributes = [.foregroundColor: UIColor(red: 0.8, green: 1, blue: 0.6, alpha: 1)]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().tintColor = UIColor(red: 0.6, green: 1, blue: 0.8, alpha: 1)

        let tabs = UITabBarAppearance()
        tabs.backgroundColor = UIColor(red: 0.4, green: 0, blue: 0.2, alpha: 1)
        UITabBar.appearance().standardAppearance = tabs
        UITabBar.appearance().scrollEdgeAppearance = tabs
        UITabBar.appearance().tintColor = UIColor(red: 0.8, green: 0.6, blue: 1, alpha: 1)
        UITabBar.appearance().unselectedItemTintColor = UIColor(red: 0.6, green: 0.8, blue: 1, alpha: 1)
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack {
                    NavigationLink("Open parcel") {
                        Text("Blue vase")
                            .navigationTitle("Contents")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                    .navigationTitle("Parcels")
                    .navigationBarTitleDisplayMode(.large)
                    .toolbar { Button("Edit") {} }
                }
                .tabItem { Label("Inbox", systemImage: "tray") }
                NavigationStack {
                    Text("No deliveries")
                        .navigationTitle("History")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(Color(red: 0.4, green: 0.2, blue: 0), for: .navigationBar)
                        .toolbarBackground(.hidden, for: .tabBar)
                }
                .tabItem { Label("Archive", systemImage: "archivebox") }
            }
        }
    }
}
