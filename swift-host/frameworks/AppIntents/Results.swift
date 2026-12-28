import Foundation
import SwiftUI
import VPhoneStrings

public protocol IntentResult: Sendable {
    associatedtype Value: _IntentValue = Never
    associatedtype Snippet = Never
    associatedtype Dialog = Never
    associatedtype OpensAppIntent: AppIntent = Never
    var value: Value? { get }
}
public protocol ReturnsValue<Value>: IntentResult {}
public protocol OpensIntent: IntentResult {}
public protocol ProvidesDialog: IntentResult where Dialog == IntentDialog {}
public protocol ShowsSnippetView: IntentResult where Snippet == _SnippetViewContainer {}
public struct _SnippetViewContainer {}

/// What Siri says. Nobody says it here.
public struct IntentDialog: ExpressibleByStringInterpolation, Sendable {
    let full: LocalizedStringResource
    public init(_ string: LocalizedStringResource) { full = string }
    public init(full: LocalizedStringResource, supporting: LocalizedStringResource, systemImageName: String? = nil) { self.full = full }
    public init(full: LocalizedStringResource, systemImageName: String) { self.full = full }
    public init(stringLiteral value: String) { full = LocalizedStringResource(stringLiteral: value) }
    public init(stringInterpolation: String.LocalizationValue.StringInterpolation) { full = LocalizedStringResource(stringInterpolation: stringInterpolation) }
}

public struct IntentResultContainer<Value: _IntentValue, OpensAppIntent: AppIntent, Snippet, Dialog>: IntentResult, @unchecked Sendable {
    public var value: Value?
    public var dialog: IntentDialog?
    public var opensIntent: OpensAppIntent?
}
extension IntentResultContainer: ReturnsValue {}
extension IntentResultContainer: OpensIntent {}
extension IntentResultContainer: ProvidesDialog where Dialog == IntentDialog {}
extension IntentResultContainer: ShowsSnippetView where Snippet == _SnippetViewContainer {}

protocol Opening { var next: (any AppIntent)? { get } }
extension IntentResultContainer: Opening { var next: (any AppIntent)? { opensIntent } }

extension Never: AppIntent, ParameterSummary {
    public typealias Intent = Never
    public static var title: LocalizedStringResource { "" }
    public init() { fatalError("Never has no value.") }
    public func perform() async throws -> Never { switch self {} }
}
extension Never: IntentResult { public var value: Never? { nil } }

// Every combination that an intent can return.
extension IntentResult {
    public static func result() -> Self
        where Self == IntentResultContainer<Never, Never, Never, Never> { Self(value: nil, dialog: nil, opensIntent: nil) }
    public static func result(view: some View) -> Self
        where Self == IntentResultContainer<Never, Never, _SnippetViewContainer, Never> { Self(value: nil, dialog: nil, opensIntent: nil) }
    public static func result(@ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Never, Never, _SnippetViewContainer, Never> { Self(value: nil, dialog: nil, opensIntent: nil) }
    public static func result(dialog: IntentDialog) -> Self
        where Self == IntentResultContainer<Never, Never, Never, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: nil) }
    public static func result(dialog: IntentDialog, view: some View) -> Self
        where Self == IntentResultContainer<Never, Never, _SnippetViewContainer, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: nil) }
    public static func result(dialog: IntentDialog, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Never, Never, _SnippetViewContainer, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: nil) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, Never, Never> { Self(value: nil, dialog: nil, opensIntent: opensIntent) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent, view: some View) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, _SnippetViewContainer, Never> { Self(value: nil, dialog: nil, opensIntent: opensIntent) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, _SnippetViewContainer, Never> { Self(value: nil, dialog: nil, opensIntent: opensIntent) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent, dialog: IntentDialog) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, Never, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: opensIntent) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent, dialog: IntentDialog, view: some View) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, _SnippetViewContainer, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: opensIntent) }
    public static func result<OpensAppIntent: AppIntent>(opensIntent: OpensAppIntent, dialog: IntentDialog, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Never, OpensAppIntent, _SnippetViewContainer, IntentDialog> { Self(value: nil, dialog: dialog, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue>(value: Value) -> Self
        where Self == IntentResultContainer<Value, Never, Never, Never> { Self(value: value, dialog: nil, opensIntent: nil) }
    public static func result<Value: _IntentValue>(value: Value, view: some View) -> Self
        where Self == IntentResultContainer<Value, Never, _SnippetViewContainer, Never> { Self(value: value, dialog: nil, opensIntent: nil) }
    public static func result<Value: _IntentValue>(value: Value, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Value, Never, _SnippetViewContainer, Never> { Self(value: value, dialog: nil, opensIntent: nil) }
    public static func result<Value: _IntentValue>(value: Value, dialog: IntentDialog) -> Self
        where Self == IntentResultContainer<Value, Never, Never, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: nil) }
    public static func result<Value: _IntentValue>(value: Value, dialog: IntentDialog, view: some View) -> Self
        where Self == IntentResultContainer<Value, Never, _SnippetViewContainer, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: nil) }
    public static func result<Value: _IntentValue>(value: Value, dialog: IntentDialog, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Value, Never, _SnippetViewContainer, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: nil) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, Never, Never> { Self(value: value, dialog: nil, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent, view: some View) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, _SnippetViewContainer, Never> { Self(value: value, dialog: nil, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, _SnippetViewContainer, Never> { Self(value: value, dialog: nil, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent, dialog: IntentDialog) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, Never, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent, dialog: IntentDialog, view: some View) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, _SnippetViewContainer, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: opensIntent) }
    public static func result<Value: _IntentValue, OpensAppIntent: AppIntent>(value: Value, opensIntent: OpensAppIntent, dialog: IntentDialog, @ViewBuilder content: () -> Group) -> Self
        where Self == IntentResultContainer<Value, OpensAppIntent, _SnippetViewContainer, IntentDialog> { Self(value: value, dialog: dialog, opensIntent: opensIntent) }
}
