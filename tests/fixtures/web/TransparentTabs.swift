import SwiftUI
import UIKit

struct TransparentTabs: View {
    init() {
        let style = UITabBarAppearance()
        style.configureWithTransparentBackground()
        UITabBar.appearance().standardAppearance = style
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView {
                Text("Archive").tag(0)
                Text("Saved").tag(1)
            }
            Capsule().fill(.indigo).frame(width: 152, height: 42)
        }
    }
}

struct LabeledTabs: View {
    init() {
        let style = UITabBarAppearance()
        style.configureWithTransparentBackground()
        UITabBar.appearance().standardAppearance = style
    }

    var body: some View {
        TabView {
            Text("All messages").tabItem { Text("Inbox") }
            Text("All files").tabItem { Text("Files") }
        }
    }
}
