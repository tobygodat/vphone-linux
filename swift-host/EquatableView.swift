/// Runs its content's body again only when `==` says that the parent passed another value. Until then the first one stays,
/// with its closures.
public struct EquatableView<Content: View & Equatable>: View {
    public var content: Content { kept.value }
    private let kept: Kept<Content>
    public init(content: Content) {
        kept = Kept(content)
        Inputs.of(Self.self).isKnown = true
    }
    public var body: some View { kept.value }
}

/// An object, so that the state of the view inside is found only by the view itself.
@MainActor private final class Unmoved<Value> {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private struct Kept<Value: Equatable>: Comparing {
    private let box: Unmoved<Value>
    var value: Value { box.value }
    init(_ value: Value) { box = Unmoved(value) }
    func isSame(as other: Self) -> Bool { value == other.value }
}

extension View where Self: Equatable {
    public func equatable() -> EquatableView<Self> { EquatableView(content: self) }
}
