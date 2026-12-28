/// The size of a view and where its lines are.
public struct ViewDimensions: Equatable, @unchecked Sendable {
    public let width, height: CGFloat
    private let view: Sized, offer: (Double?, Double?)
    @MainActor init(_ view: Sized, _ width: Double?, _ height: Double?) {
        let size = view.size(width, height)
        (self.width, self.height, self.view, offer) = (size.width, size.height, view, (width, height))
    }
    public static func == (a: Self, b: Self) -> Bool { a.width == b.width && a.height == b.height }

    public subscript(guide: HorizontalAlignment) -> CGFloat { MainActor.assumeIsolated { view.line(guide.line, true, offer.0, offer.1) } }
    public subscript(guide: VerticalAlignment) -> CGFloat { MainActor.assumeIsolated { view.line(guide.line, false, offer.0, offer.1) } }
    public subscript(explicit guide: HorizontalAlignment) -> CGFloat? {
        MainActor.assumeIsolated { view.guide(guide.line, true, offer.0, offer.1).map { CGFloat($0) } }
    }
    public subscript(explicit guide: VerticalAlignment) -> CGFloat? {
        MainActor.assumeIsolated { view.guide(guide.line, false, offer.0, offer.1).map { CGFloat($0) } }
    }
}
