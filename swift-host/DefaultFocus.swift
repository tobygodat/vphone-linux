public struct DefaultFocusEvaluationPriority: Sendable {
    private let name: String
    public static let automatic = Self(name: "automatic"), userInitiated = Self(name: "userInitiated")
}

extension View {
    /// The field with this value gets the focus when the view appears. No recording shows when exactly an iPhone does this.
    public func defaultFocus<Value: Hashable>(
        _ binding: FocusState<Value>.Binding, _ value: Value, priority: DefaultFocusEvaluationPriority = .automatic
    ) -> some View {
        onAppear { binding.wrappedValue = value }
    }
}
