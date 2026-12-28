import FoundationEssentials

/// An iPhone in portrait shows only a table's first column, as a plain list without headers.
public struct Table: View {
    private let list: List
    private let columns: TableRowMaker

    private init(_ columns: TableRowMaker?, _ list: List) { (self.columns, self.list) = (columns ?? TableRowMaker { _ in Group {} }, list) }

    public var body: some View { list.listStyle(.plain).environment(\.tableRow, columns) }

    // Rows from data.
    public init<Data: RandomAccessCollection>(_ data: Data, @TableColumnBuilder<Data.Element, Never> columns: () -> TableColumns<Data.Element, Never>)
        where Data.Element: Identifiable {
        self.init(columns().first, List { ForEach(data) { TableRow($0) } })
    }
    public init<Data: RandomAccessCollection>(
        _ data: Data, selection: Binding<Data.Element.ID?>, @TableColumnBuilder<Data.Element, Never> columns: () -> TableColumns<Data.Element, Never>
    ) where Data.Element: Identifiable {
        self.init(columns().first, List(selection: selection) { ForEach(data) { TableRow($0) } })
    }
    public init<Data: RandomAccessCollection>(
        _ data: Data, selection: Binding<Set<Data.Element.ID>>, @TableColumnBuilder<Data.Element, Never> columns: () -> TableColumns<Data.Element, Never>
    ) where Data.Element: Identifiable {
        self.init(columns().first, List(selection: selection) { ForEach(data) { TableRow($0) } })
    }
    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Data.Element, Sort> columns: () -> TableColumns<Data.Element, Sort>
    ) where Data.Element: Identifiable, Data.Element == Sort.Compared {
        self.init(columns().first, List { ForEach(data) { TableRow($0) } })
    }
    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, selection: Binding<Data.Element.ID?>, sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Data.Element, Sort> columns: () -> TableColumns<Data.Element, Sort>
    ) where Data.Element: Identifiable, Data.Element == Sort.Compared {
        self.init(columns().first, List(selection: selection) { ForEach(data) { TableRow($0) } })
    }
    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, selection: Binding<Set<Data.Element.ID>>, sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Data.Element, Sort> columns: () -> TableColumns<Data.Element, Sort>
    ) where Data.Element: Identifiable, Data.Element == Sort.Compared {
        self.init(columns().first, List(selection: selection) { ForEach(data) { TableRow($0) } })
    }

    // Rows of the app's own.
    public init<Value: Identifiable>(
        of type: Value.Type, @TableColumnBuilder<Value, Never> columns: () -> TableColumns<Value, Never>, @ViewBuilder rows: () -> Group
    ) { self.init(columns().first, List(content: rows)) }
    public init<Value: Identifiable>(
        of type: Value.Type, selection: Binding<Value.ID?>,
        @TableColumnBuilder<Value, Never> columns: () -> TableColumns<Value, Never>, @ViewBuilder rows: () -> Group
    ) { self.init(columns().first, List(selection: selection, content: rows)) }
    public init<Value: Identifiable>(
        of type: Value.Type, selection: Binding<Set<Value.ID>>,
        @TableColumnBuilder<Value, Never> columns: () -> TableColumns<Value, Never>, @ViewBuilder rows: () -> Group
    ) { self.init(columns().first, List(selection: selection, content: rows)) }
    public init<Value: Identifiable, Sort: SortComparator>(
        of type: Value.Type = Value.self, sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value, Sort> columns: () -> TableColumns<Value, Sort>, @ViewBuilder rows: () -> Group
    ) where Sort.Compared == Value { self.init(columns().first, List(content: rows)) }
    public init<Value: Identifiable, Sort: SortComparator>(
        of type: Value.Type = Value.self, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value, Sort> columns: () -> TableColumns<Value, Sort>, @ViewBuilder rows: () -> Group
    ) where Sort.Compared == Value { self.init(columns().first, List(selection: selection, content: rows)) }
    public init<Value: Identifiable, Sort: SortComparator>(
        of type: Value.Type = Value.self, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value, Sort> columns: () -> TableColumns<Value, Sort>, @ViewBuilder rows: () -> Group
    ) where Sort.Compared == Value { self.init(columns().first, List(selection: selection, content: rows)) }
}

public struct TableRow<Value: Identifiable>: View {
    @Environment(\.tableRow) private var row
    private let value: Value
    public init(_ value: Value) { self.value = value }
    public var body: some View { row.make(value).tag(value.id) }
}

/// What the first column shows for a value.
struct TableRowMaker {
    let make: (Any) -> Group
}
private struct TableRowKey: EnvironmentKey {
    static var defaultValue: TableRowMaker { TableRowMaker { _ in Group {} } }
}
extension EnvironmentValues {
    fileprivate var tableRow: TableRowMaker {
        get { self[TableRowKey.self] }
        set { self[TableRowKey.self] = newValue }
    }
}

/// Titles, widths and sort orders have no place to show on an iPhone.
public struct TableColumn<RowValue: Identifiable, Sort> {
    fileprivate let row: TableRowMaker

    public init(_ title: Text, @ViewBuilder content: @escaping (RowValue) -> Group) { row = TableRowMaker { content($0 as! RowValue) } }
    @_disfavoredOverload public init(_ title: some StringProtocol, @ViewBuilder content: @escaping (RowValue) -> Group) {
        self.init(Text(String(title)), content: content)
    }

    public init(_ title: Text, value: KeyPath<RowValue, String>) where Sort == Never { self.init(title) { Text($0[keyPath: value]) } }
    @_disfavoredOverload public init(_ title: some StringProtocol, value: KeyPath<RowValue, String>) where Sort == Never {
        self.init(Text(String(title)), value: value)
    }

    public init(_ title: Text, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard)
        where Sort == KeyPathComparator<RowValue> { self.init(title) { Text($0[keyPath: value]) } }
    @_disfavoredOverload public init(_ title: some StringProtocol, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard)
        where Sort == KeyPathComparator<RowValue> { self.init(Text(String(title)), value: value) }

    public init<V: Comparable>(_ title: Text, value: KeyPath<RowValue, V>, @ViewBuilder content: @escaping (RowValue) -> Group)
        where Sort == KeyPathComparator<RowValue> { self.init(title, content: content) }
    public init<V: Comparable>(_ title: Text, value: KeyPath<RowValue, V?>, @ViewBuilder content: @escaping (RowValue) -> Group)
        where Sort == KeyPathComparator<RowValue> { self.init(title, content: content) }
    public init<V, C: SortComparator>(_ title: Text, value: KeyPath<RowValue, V>, comparator: C, @ViewBuilder content: @escaping (RowValue) -> Group)
        where Sort == KeyPathComparator<RowValue>, C.Compared == V { self.init(title, content: content) }
    @_disfavoredOverload public init<V: Comparable>(
        _ title: some StringProtocol, value: KeyPath<RowValue, V>, @ViewBuilder content: @escaping (RowValue) -> Group
    ) where Sort == KeyPathComparator<RowValue> { self.init(title, content: content) }
    @_disfavoredOverload public init<V: Comparable>(
        _ title: some StringProtocol, value: KeyPath<RowValue, V?>, @ViewBuilder content: @escaping (RowValue) -> Group
    ) where Sort == KeyPathComparator<RowValue> { self.init(title, content: content) }
    @_disfavoredOverload public init<V, C: SortComparator>(
        _ title: some StringProtocol, value: KeyPath<RowValue, V>, comparator: C, @ViewBuilder content: @escaping (RowValue) -> Group
    ) where Sort == KeyPathComparator<RowValue>, C.Compared == V { self.init(title, content: content) }

    public init(_ title: Text, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Group)
        where Sort: SortComparator, Sort.Compared == RowValue { self.init(title, content: content) }
    @_disfavoredOverload public init(_ title: some StringProtocol, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Group)
        where Sort: SortComparator, Sort.Compared == RowValue { self.init(title, content: content) }

    public func width(_ width: Double? = nil) -> Self { self }
    public func width(min: Double? = nil, ideal: Double? = nil, max: Double? = nil) -> Self { self }
    public func alignment(_ alignment: TableColumnAlignment) -> Self { self }
    public func customizationID(_ id: String) -> Self { self }
    public func defaultVisibility(_ visibility: Visibility) -> Self { self }
}
public struct TableColumnAlignment: Hashable, Sendable {
    private let name: Int
    public static let automatic = Self(name: 0), leading = Self(name: 1), center = Self(name: 2), trailing = Self(name: 3), numeric = Self(name: 4)
}

public struct TableColumns<RowValue: Identifiable, Sort> {
    let first: TableRowMaker?
}
@resultBuilder public enum TableColumnBuilder<RowValue: Identifiable, Sort> {
    public typealias Columns = TableColumns<RowValue, Sort>
    public static func buildExpression(_ column: TableColumn<RowValue, Sort>) -> Columns { Columns(first: column.row) }
    public static func buildExpression(_ columns: Columns) -> Columns { columns }
    public static func buildBlock(_ columns: Columns...) -> Columns { Columns(first: columns.lazy.compactMap(\.first).first) }
    public static func buildOptional(_ columns: Columns?) -> Columns { columns ?? Columns(first: nil) }
    public static func buildEither(first: Columns) -> Columns { first }
    public static func buildEither(second: Columns) -> Columns { second }
    public static func buildLimitedAvailability(_ columns: Columns) -> Columns { columns }
}

/// Every style looks the same with one column.
@MainActor public protocol TableStyle {}
public struct AutomaticTableStyle: TableStyle { public init() {} }
public struct InsetTableStyle: TableStyle { public init() {} }
extension TableStyle where Self == AutomaticTableStyle { public static var automatic: Self { Self() } }
extension TableStyle where Self == InsetTableStyle { public static var inset: Self { Self() } }
extension View {
    public func tableStyle(_ style: some TableStyle) -> some View { self }
    public func tableColumnHeaders(_ visibility: Visibility) -> some View { self }
}
