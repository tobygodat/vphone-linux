/// When the scopes of a search show.
public struct SearchScopeActivation: Sendable {
    let isEarly: Bool
    public static let automatic = Self(isEarly: false), onTextEntry = Self(isEarly: false), onSearchPresentation = Self(isEarly: true)
}

/// The scopes for the search field inside a view.
@MainActor final class ScopeChoice {
    var picker = Group([])
    var isEarly = false
    private var isTyped = false

    /// As recorded in SearchScopes, scopes that wait for the first letter stay until the search is closed, also when the text is empty again.
    func shows(_ isActive: Bool, _ text: String) -> Bool {
        isTyped = isActive && (isTyped || !text.isEmpty)
        return isActive && (isEarly || isTyped)
    }
}

extension View {
    public func searchScopes<Value: Hashable>(_ scope: Binding<Value>, @ViewBuilder scopes: () -> Group) -> some View {
        searchScopes(scope, activation: .automatic, scopes)
    }

    public func searchScopes<Value: Hashable>(
        _ scope: Binding<Value>, activation: SearchScopeActivation, @ViewBuilder _ scopes: () -> Group
    ) -> some View {
        let picker = Picker("", selection: scope, content: scopes).pickerStyle(.segmented).group, content = group
        return Group { tree in
            tree.keep { (last: ScopeChoice?) in
                let choice = last ?? ScopeChoice()
                (choice.picker, choice.isEarly) = (picker, activation.isEarly)
                return choice
            } _: { choice in
                tree.render(content.environment { $0[.searchScopes, default: nil] = choice })
            }
        }
    }
}
