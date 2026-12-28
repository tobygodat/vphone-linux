/// What is selected in a field, or where its insertion point is.
public struct TextSelection: Equatable, Hashable, Sendable {
    public enum Indices: Equatable, Hashable, Sendable {
        case selection(Range<String.Index>)
        case multiSelection(RangeSet<String.Index>)
    }
    public var indices: Indices
    public var affinity = TextSelectionAffinity.automatic
    public init(range: Range<String.Index>) { indices = .selection(range) }
    public init(ranges: RangeSet<String.Index>) { indices = .multiSelection(ranges) }
    public init(insertionPoint: String.Index) { self.init(range: insertionPoint..<insertionPoint) }
    public var isInsertion: Bool {
        switch indices {
        case .selection(let range): range.isEmpty
        case .multiSelection(let ranges): ranges.isEmpty
        }
    }
}

public enum TextSelectionAffinity: Hashable, Sendable { case automatic, upstream, downstream }

extension Binding where Value == String {
    /// The text of a field that puts the insertion point behind what was entered.
    @MainActor fileprivate func moving(_ selection: Binding<TextSelection?>) -> Binding<String> {
        Binding(get: { wrappedValue }, set: {
            wrappedValue = $0
            selection.wrappedValue = TextSelection(insertionPoint: $0.endIndex)
        })
    }
}

extension TextField where Label == Text {
    /// The selection isn't drawn. `enter` replaces the whole text and leaves the insertion point at its end.
    @_disfavoredOverload public init(
        _ title: some StringProtocol, text: Binding<String>, selection: Binding<TextSelection?>, prompt: Text? = nil, axis: Axis? = nil
    ) {
        self.init(title, text: text.moving(selection), prompt: prompt, axis: axis ?? .horizontal)
    }
}

extension TextEditor {
    public init(text: Binding<String>, selection: Binding<TextSelection?>) { self.init(text: text.moving(selection)) }
}
