import SwiftUI

// Names of SwiftUI for packages that work with every kind of content. The host has no tables and no rotors, and never shows a preview.

public enum Preview {
    public struct ViewTraits: Sendable {}
}

@preconcurrency @MainActor public struct PreviewTrait<T>: Sendable {
    public static func modifier(_ modifier: some PreviewModifier) -> PreviewTrait where T == Preview.ViewTraits { PreviewTrait() }
}

@preconcurrency @MainActor public protocol PreviewModifier {
    associatedtype Context = Void
    associatedtype Body: View
    typealias Content = ModifiedViewContent
    static func makeSharedContext() async throws -> Context
    @ViewBuilder func body(content: Content, context: Context) -> Body
}
extension PreviewModifier where Context == Void {
    public static func makeSharedContext() async throws {}
}

@preconcurrency @MainActor public protocol CustomizableToolbarContent: ToolbarContent {}

@preconcurrency @MainActor public protocol AccessibilityRotorContent {
    associatedtype Body: AccessibilityRotorContent
    @AccessibilityRotorContentBuilder var body: Body { get }
}
extension Never: AccessibilityRotorContent {}

@resultBuilder public enum AccessibilityRotorContentBuilder {
    public static func buildBlock<Content: AccessibilityRotorContent>(_ content: Content) -> Content { content }
}

public struct _GraphValue<Value> {
    public subscript<Part>(_ path: KeyPath<Value, Part>) -> _GraphValue<Part> { _GraphValue<Part>() }
}
public struct _TableColumnInputs {}
public struct _TableColumnOutputs {}

@preconcurrency @MainActor public protocol TableColumnContent<TableRowValue, TableColumnSortComparator> {
    associatedtype TableRowValue: Identifiable = Never
    associatedtype TableColumnSortComparator = Never
    associatedtype TableColumnBody: TableColumnContent
    var tableColumnBody: TableColumnBody { get }
    nonisolated static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs
}
extension Never: TableColumnContent {
    public var tableColumnBody: Never { fatalError() }
    public nonisolated static func _makeContent(content: _GraphValue<Never>, inputs: _TableColumnInputs) -> _TableColumnOutputs { _TableColumnOutputs() }
}

@resultBuilder public enum TableColumnBuilder<RowValue: Identifiable, Sort> {
    public static func buildBlock<Column: TableColumnContent>(_ column: Column) -> Column
    where Column.TableRowValue == RowValue, Column.TableColumnSortComparator == Sort { column }
}

@preconcurrency @MainActor public protocol TableRowContent<TableRowValue> {
    associatedtype TableRowValue: Identifiable = Never
    associatedtype TableRowBody: TableRowContent
    var tableRowBody: TableRowBody { get }
}
extension Never: TableRowContent { public var tableRowBody: Never { fatalError() } }

@resultBuilder public enum TableRowBuilder<Value: Identifiable> {
    public static func buildBlock<Row: TableRowContent>(_ row: Row) -> Row where Row.TableRowValue == Value { row }
}
