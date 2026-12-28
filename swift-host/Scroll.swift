/// The space that `contentMargins` puts around the content of a scroll view: above, leading, below and trailing.
final class MarginNote: Note {
    let margins: [Double?]
    init(_ margins: [Double?]) { self.margins = margins }
    override func json() -> String {
        margins.allSatisfy { $0 == nil } ? "" : ",\"margins\":[\(margins.map { $0.map { "\($0)" } ?? "null" }.joined(separator: ","))]"
    }
}

extension Node {
    var margins: [Double?] { (list as? MarginNote)?.margins ?? [nil, nil, nil, nil] }
}

extension View {
    /// Runs the action when the view was not on the screen before, then builds the screen again.
    public func onAppear(perform action: (() -> Void)? = nil) -> some View {
        guard let action else { return group }
        let group = group
        return Group { $0.render(group, onAppear: action) }
    }

    /// Runs the action when the view is no longer on the screen, then builds the screen again.
    public func onDisappear(perform action: (() -> Void)? = nil) -> some View {
        guard let action else { return group }
        let group = group
        return Group { $0.render(group, onDisappear: action) }
    }
}
