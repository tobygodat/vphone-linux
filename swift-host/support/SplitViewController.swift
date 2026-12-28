import UIKit

/// Only its names, for packages that describe every type of UIKit. An app can't make one.
open class UISplitViewController: UIViewController {
    public enum DisplayMode: Int, Sendable { case automatic, secondaryOnly, oneBesideSecondary, oneOverSecondary, twoBesideSecondary, twoOverSecondary, twoDisplaceSecondary }
    public enum DisplayModeButtonVisibility: Int, Sendable { case automatic, never, always }
    public enum SplitBehavior: Int, Sendable { case automatic, tile, overlay, displace }
    public enum Column: Int, Sendable { case primary, supplementary, secondary, compact, inspector }
    public enum Style: Int, Sendable { case unspecified, doubleColumn, tripleColumn }
    public enum PrimaryEdge: Int, Sendable { case leading, trailing }
    public enum BackgroundStyle: Int, Sendable { case none, sidebar }
    public enum LayoutEnvironment: Int, Sendable { case none, expanded, collapsed }

    @available(*, unavailable, message: "The host has no split view controllers")
    public init(style: Style) { fatalError() }
    @available(*, unavailable, message: "The host has no split view controllers")
    public override init(nibName: String?, bundle: Bundle?) { fatalError() }
    public required init?(coder: NSCoder) { nil }
}
