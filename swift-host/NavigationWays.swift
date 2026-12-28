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
        /// A list in a column of a split view has something selected, which opens the next column.
        case selection(deselect: () -> Void)
        /// A `NavigationStack` fills the column of a split view.
        case stack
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
    var append: (AnyHashable) -> Void
    /// Whether it belongs to a `NavigationView`, which shares no bar with a container inside it.
    var isLegacy = false
    /// Whether a tab on it is being built. The title and items of a stack in there show nowhere.
    var isInTab = false
    /// Takes this screen away again, if something opened it.
    var refuse: (() -> Void)?
    /// Whether a value in the path opened it.
    var isOfValue = false
    /// Set in a column of a split view.
    var column: SplitColumn?
}

/// What a column of a split view learns from the views in it.
struct SplitColumn {
    /// Goes back to the column below.
    var back: (() -> Void)?
    /// Whether a `NavigationStack` fills the column, and has the bars.
    var holdsStack = false
    /// Selects a value in the list around a link. Returns false if the list has values of another type.
    var select: ((AnyHashable) -> Bool)?
}
