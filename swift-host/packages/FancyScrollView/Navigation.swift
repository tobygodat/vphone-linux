import SwiftUI

// The package reaches for the UINavigationController behind SwiftUI's stack, which the host doesn't have.
extension View {
    func hideNavigationBarWithoutLosingSwipeBack(_ hidden: Bool) -> some View { navigationBarHidden(hidden) }
    /// The package turns the edge swipe on again for a hidden bar. The host leaves the swipe as it is.
    func hackNavigationToAllowSwipeBackWhenHidden() -> some View { self }
}
