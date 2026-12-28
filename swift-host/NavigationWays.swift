// Every app links these, because the tree holds them. They stand apart so that apps without navigation leave out the rest.

/// A way from one navigation screen to another, which a link or `navigationDestination` offers while its view is there.
struct Way {
    enum Kind {
        /// A link to its own destination. The key is its place on its screen.
        case link(key: [Identity])
        /// A binding opens and closes the screen.
        case bound(isOpen: () -> Bool, close: () -> Void)
        /// For all values of a type.
        case values(ObjectIdentifier)
    }
    let kind: Kind
    let destination: (AnyHashable?) -> Group
}

/// What a link needs to know of the navigation screen around it.
struct NavigationScreen {
    /// How long the place of the screen is. What follows is the place on it, which stays the same when a value opens a
    /// screen below.
    var base = 0
    var scope = ScreenScope()
    let push: ([Identity]) -> Void
    /// Goes back from the screen that a link pushed last.
    let pop: () -> Void
    let append: (AnyHashable) -> Void
}
