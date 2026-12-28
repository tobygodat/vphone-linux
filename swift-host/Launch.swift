/// How an app that starts through UIKit gets its views on screen. Other apps never use this.
@_spi(Resources) @MainActor public enum Launch {
    /// Runs after the app is made and before its first view. Returns what goes around that view.
    public static var begin: (() -> (any View) -> any View)?
    /// Runs once the first screen is built.
    public static var shown: [() -> Void] = []

    static func root(_ view: any View) -> any View { begin.map { begin in building { begin()(view) } } ?? view }

    /// Views made before the first screen can have state, like an App's own.
    private static func building<Result>(_ make: () -> Result) -> Result {
        Host.buildingRoot = true
        defer { Host.buildingRoot = false }
        return make()
    }

    /// Makes the app active. Only set by views that read the scene phase before that, which see it change.
    nonisolated(unsafe) static var activate: (@MainActor (ViewTree) -> Void)?
    nonisolated(unsafe) private(set) static var isActive = false

    static func finish(_ root: ViewTree) {
        // As recorded, views appear while the app is inactive.
        _ = root.nodes
        isActive = true
        activate?(root)
        guard !shown.isEmpty else { return }
        _ = Host.settled(root)
        while !shown.isEmpty { shown.removeFirst()() }
    }

    /// Starts the host with a view that UIKit code made.
    public static func run(_ view: () -> any View) throws {
        Host.start()
        try Host.run(building(view))
    }

    /// The text field with the focus gives it up. Returns whether there was one.
    public static func endEditing() -> Bool { Host.endEditing() }
    /// Whether SwiftUI shows a sheet, cover or dialog.
    public static var showsSheet: Bool { Host.showsSheet }
    public static func fail(_ message: String) { Host.unsupported = Host.unsupported ?? message }
}

@_spi(Resources) extension Group {
    public init(any view: any View) { self = view.group }
}
