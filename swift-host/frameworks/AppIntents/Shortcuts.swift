import Foundation
@_spi(Resources) import SwiftUI
import VPhoneStrings

/// Kept only so that apps compile: there is no Siri, Spotlight or Shortcuts app to offer them.
public protocol AppShortcutsProvider: Sendable {
    @AppShortcutsBuilder static var appShortcuts: [AppShortcut] { get }
    static var shortcutTileColor: ShortcutTileColor { get }
}
extension AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor { .blue }
    public static func updateAppShortcutParameters() {
        reached("AppShortcutsProvider.updateAppShortcutParameters", "there is no Siri or Shortcuts app")
    }
}
public enum ShortcutTileColor: Sendable {
    case red, orange, tangerine, yellow, lime, teal, lightBlue, blue, navy, grape, purple, pink, grayBlue, grayGreen, grayBrown
}
public struct AppShortcut {
    public init<Intent: AppIntent>(intent: Intent, phrases: [AppShortcutPhrase<Intent>], shortTitle: LocalizedStringResource? = nil, systemImageName: String? = nil) {}
}
@resultBuilder public enum AppShortcutsBuilder {
    public static func buildExpression(_ shortcut: AppShortcut) -> [AppShortcut] { [shortcut] }
    public static func buildBlock(_ parts: [AppShortcut]...) -> [AppShortcut] { parts.flatMap { $0 } }
    public static func buildOptional(_ part: [AppShortcut]?) -> [AppShortcut] { part ?? [] }
    public static func buildEither(first part: [AppShortcut]) -> [AppShortcut] { part }
    public static func buildEither(second part: [AppShortcut]) -> [AppShortcut] { part }
    public static func buildLimitedAvailability(_ part: [AppShortcut]) -> [AppShortcut] { part }
}
public enum AppShortcutPhraseToken: Hashable, Sendable { case applicationName }
public struct AppShortcutPhrase<Intent: AppIntent>: ExpressibleByStringInterpolation {
    public init(_ value: String) {}
    public init(stringLiteral value: String) {}
    public init(stringInterpolation: StringInterpolation) {}
    public struct StringInterpolation: StringInterpolationProtocol {
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) {}
        public mutating func appendInterpolation(_ token: AppShortcutPhraseToken) {}
        public mutating func appendInterpolation<Value: _IntentValue & Sendable>(_ parameter: KeyPath<Intent, IntentParameter<Value>>) {}
    }
}

// The sentence that Shortcuts shows for an intent.
public protocol ParameterSummary { associatedtype Intent: AppIntent }
public struct ParameterSummaryString<Intent: AppIntent>: ExpressibleByStringInterpolation {
    public init(_ value: String) {}
    public init(stringLiteral value: String) {}
    public init(stringInterpolation: StringInterpolation) {}
    public struct StringInterpolation: StringInterpolationProtocol {
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) {}
        public mutating func appendInterpolation<Value: _IntentValue & Sendable>(_ parameter: KeyPath<Intent, IntentParameter<Value>>) {}
    }
}
public struct IntentParameterSummary<Intent: AppIntent>: ParameterSummary {
    public init(_ string: ParameterSummaryString<Intent>, table: String? = nil) {}
    public init(_ string: ParameterSummaryString<Intent>, table: String? = nil, @ParameterKeyPathsBuilder _ others: () -> [PartialKeyPath<Intent>]) {}
    public init(@ParameterKeyPathsBuilder _ others: () -> [PartialKeyPath<Intent>]) {}
    public init() {}
    @resultBuilder public enum ParameterKeyPathsBuilder {
        public static func buildExpression<Value: _IntentValue & Sendable>(_ parameter: KeyPath<Intent, IntentParameter<Value>>) -> PartialKeyPath<Intent> { parameter }
        public static func buildBlock(_ parameters: PartialKeyPath<Intent>...) -> [PartialKeyPath<Intent>] { parameters }
    }
}
@resultBuilder public enum ParameterSummaryBuilder<Intent: AppIntent> {
    public static func buildExpression<S: ParameterSummary>(_ summary: S) -> S where S.Intent == Intent { summary }
    public static func buildBlock<S: ParameterSummary>(_ summary: S) -> S where S.Intent == Intent { summary }
}
public enum HasValueComparisonOperator { case hasNoValue, hasAnyValue }
public enum EquatableComparisonOperator { case notEqualTo, equalTo }
public enum OneOfComparisonOperator { case oneOf }
public enum ComparableComparisonOperator { case lessThan, lessThanOrEqualTo, greaterThan, greaterThanOrEqualTo }
public struct ParameterSummaryWhenCondition<Intent: AppIntent, WhenCondition: ParameterSummary, Otherwise: ParameterSummary>: ParameterSummary {
    public init<Value>(_ parameter: KeyPath<Intent, IntentParameter<Value>>, _ comparison: HasValueComparisonOperator,
                       @ParameterSummaryBuilder<Intent> _ when: () -> WhenCondition, @ParameterSummaryBuilder<Intent> otherwise: () -> Otherwise) {}
    public init<Value>(_ parameter: KeyPath<Intent, IntentParameter<Value>>, _ comparison: EquatableComparisonOperator, _ value: Value.ValueType,
                       @ParameterSummaryBuilder<Intent> _ when: () -> WhenCondition, @ParameterSummaryBuilder<Intent> otherwise: () -> Otherwise) {}
    public init<Value>(_ parameter: KeyPath<Intent, IntentParameter<Value>>, _ comparison: OneOfComparisonOperator, _ values: [Value.ValueType],
                       @ParameterSummaryBuilder<Intent> _ when: () -> WhenCondition, @ParameterSummaryBuilder<Intent> otherwise: () -> Otherwise) {}
    public init<Value>(_ parameter: KeyPath<Intent, IntentParameter<Value>>, _ comparison: ComparableComparisonOperator, _ value: Value.ValueType,
                       @ParameterSummaryBuilder<Intent> _ when: () -> WhenCondition, @ParameterSummaryBuilder<Intent> otherwise: () -> Otherwise) {}
}
public protocol _ParameterSummarySwitchCase {
    associatedtype Intent: AppIntent
    associatedtype Value: _IntentValue
}
public struct ParameterSummarySwitchCondition<Intent: AppIntent, Value: _IntentValue, CaseCondition: _ParameterSummarySwitchCase>: ParameterSummary {
    public init(_ parameter: KeyPath<Intent, IntentParameter<Value>>, @ParameterSummaryCaseBuilder<Intent, Value> _ cases: () -> CaseCondition) {}
}
public struct ParameterSummaryCaseCondition<Intent: AppIntent, Value: _IntentValue, Summary: ParameterSummary>: _ParameterSummarySwitchCase {
    public init(_ value: Value, @ParameterSummaryBuilder<Intent> _ summary: () -> Summary) {}
    public init(_ values: [Value], @ParameterSummaryBuilder<Intent> _ summary: () -> Summary) {}
}
public struct ParameterSummaryDefaultCaseCondition<Intent: AppIntent, Value: _IntentValue, Summary: ParameterSummary>: _ParameterSummarySwitchCase {
    public init(@ParameterSummaryBuilder<Intent> _ summary: () -> Summary) {}
}
public struct ParameterSummaryTupleCaseCondition<Intent: AppIntent, Value: _IntentValue>: _ParameterSummarySwitchCase {}
@resultBuilder public enum ParameterSummaryCaseBuilder<Intent: AppIntent, Value: _IntentValue> {
    public static func buildExpression<C: _ParameterSummarySwitchCase>(_ part: C) -> C where C.Intent == Intent, C.Value == Value { part }
    public static func buildBlock<each C: _ParameterSummarySwitchCase>(_ parts: repeat each C) -> ParameterSummaryTupleCaseCondition<Intent, Value> {
        ParameterSummaryTupleCaseCondition()
    }
}
