public struct UnitPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double = 0, y: Double = 0) { (self.x, self.y) = (x, y) }

    public static let zero = Self(x: 0, y: 0)
    public static let topLeading = Self(x: 0, y: 0)
    public static let top = Self(x: 0.5, y: 0)
    public static let topTrailing = Self(x: 1, y: 0)
    public static let leading = Self(x: 0, y: 0.5)
    public static let center = Self(x: 0.5, y: 0.5)
    public static let trailing = Self(x: 1, y: 0.5)
    public static let bottomLeading = Self(x: 0, y: 1)
    public static let bottom = Self(x: 0.5, y: 1)
    public static let bottomTrailing = Self(x: 1, y: 1)

    var json: String { "[\(x),\(y)]" }

    /// The name of a corner, a side's middle or the center.
    var name: String? {
        let names = ["topLeading", "top", "topTrailing", "leading", "center", "trailing", "bottomLeading", "bottom", "bottomTrailing"]
        guard [0, 0.5, 1].contains(x), [0, 0.5, 1].contains(y) else { return nil }
        return names[Int(y * 6 + x * 2)]
    }
}
