import SwiftUI
import UIKit

@main
struct StackedTabs: App {
    init() {
        let tabs = UITabBarAppearance()
        let style = tabs.stackedLayoutAppearance
        style.normal.iconColor = UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        style.normal.titleTextAttributes = [.foregroundColor: UIColor(red: 0.6, green: 0.4, blue: 0.2, alpha: 1)]
        style.selected.iconColor = UIColor(red: 0.8, green: 0.2, blue: 0.4, alpha: 1)
        style.selected.titleTextAttributes = [.foregroundColor: UIColor(red: 0.4, green: 0.2, blue: 0.8, alpha: 1)]
        UITabBar.appearance().standardAppearance = tabs
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                Text("All messages").tabItem { Label("Inbox", systemImage: "tray") }
                Text("All files").tabItem { Label("Files", systemImage: "folder") }
            }
        }
    }
}
