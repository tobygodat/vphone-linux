/// The edit mode of one screen, for views that no `.environment(\.editMode)` gives another.
@MainActor final class EditState: Source {
    private var mode = EditMode.inactive
    /// Empties the selection of a list when Edit or Done is tapped.
    var clear: (() -> Void)?

    static func of(_ tree: ViewTree) -> EditState {
        let scope = tree.screen?.scope ?? tree.level.scope
        if let state = scope.editing as? EditState { return state }
        let state = EditState()
        scope.editing = state
        return state
    }

    static func mode(in tree: ViewTree) -> Binding<EditMode> {
        if let outer = tree.environment[.editMode, default: nil as Binding<EditMode>?] { return outer }
        let state = of(tree)
        return Binding(get: {
            state.read()
            return state.mode
        }, set: {
            guard state.mode != $0 else { return }
            state.mode = $0
            state.changed()
        })
    }
}

public struct EditButton: View, Primitive {
    public init() {}
    public var body: Group {
        Group { tree in
            let (mode, state) = (EditState.mode(in: tree), EditState.of(tree))
            let isEditing = mode.wrappedValue.isEditing
            return tree.render(Button(isEditing ? "Done" : "Edit") {
                state.clear?()
                mode.wrappedValue = isEditing ? .inactive : .active
            }.group)
        }
    }
}

/// The selection of a list, whatever its type.
@MainActor struct Picks {
    let type: ObjectIdentifier
    let has: (AnyHashable) -> Bool
    let pick: (AnyHashable, _ isEditing: Bool) -> Void
    /// Only for a list where several rows can be selected.
    var clear: (() -> Void)?

    init<Value: Hashable>(_ selection: Binding<Value?>) {
        type = ObjectIdentifier(Value.self)
        has = { $0.base as? Value == selection.wrappedValue }
        pick = { value, _ in selection.wrappedValue = value.base as? Value }
    }

    init<Value: Hashable>(_ selection: Binding<Set<Value>>) {
        type = ObjectIdentifier(Value.self)
        has = { ($0.base as? Value).map(selection.wrappedValue.contains) ?? false }
        pick = { value, isEditing in
            guard let value = value.base as? Value else { return }
            if !isEditing { selection.wrappedValue = [value] }
            else if selection.wrappedValue.contains(value) { selection.wrappedValue.remove(value) }
            else { selection.wrappedValue.insert(value) }
        }
        clear = { if !selection.wrappedValue.isEmpty { selection.wrappedValue = [] } }
    }

    /// The tag of a row, or else its ID in the `ForEach`. Another type can't be selected.
    fileprivate func value(of row: Node) -> AnyHashable? {
        if row.hasOptionalTag { return nil }
        var (value, cell) = (row.tag, row.cell)
        while value == nil, let known = cell { (value, cell) = (known.rows == nil ? nil : known.id, known.outer) }
        return value.flatMap { ObjectIdentifier(Swift.type(of: $0.base)) == type ? $0 : nil }
    }
}

extension Node {
    /// This row, or those of this section, as they look and act while the list is edited or has a selection.
    @MainActor func edited(_ isEditing: Bool, _ picks: Picks?) -> Node {
        if rowTraits?.part != nil || kind == "skip" { return self }
        if isSection {
            var section = self
            section.children = children?.map { $0.edited(isEditing, picks) }
            return section
        }
        let value = picks?.value(of: self)
        let edits = isEditing ? rowTraits?.edits?.rows : nil
        let canDelete = edits?.delete != nil && rowTraits?.keeps != true, canMove = edits?.move != nil && rowTraits?.staysPut != true
        guard value != nil || canDelete || canMove, rowTraits?.opened == nil else { return self }
        var row = self
        let names = leaves().compactMap { $0.label ?? $0.title }
        if let value, let picks, !holdsControl {
            row = Group([row]).tapped { picks.pick(value, isEditing) }.finished[0]
        }
        if canDelete, row.children == nil { row.label = "Remove, " + names.joined(separator: ", ") }
        if canMove {
            var handle = Node(kind: "button", title: "line.3.horizontal", label: "Reorder " + names.joined(separator: ", "), tap: {}, ordered: true)
            (handle.isSymbol, handle.foreground) = (true, .gray)
            row.row = nil
            row = Node(kind: "row", children: [row, Node(kind: "spacer"), handle], ordered: true)
        }
        (row.cell, row.appears, row.row) = (cell, appears, self.row)
        let isPicked = value.map { picks!.has($0) } ?? false
        row.changeRow {
            $0.isPicked = isPicked
            if canDelete { $0.mark = "remove" } else if isEditing, picks?.clear != nil, value != nil { $0.mark = isPicked ? "picked" : "open" }
        }
        return row
    }
}
