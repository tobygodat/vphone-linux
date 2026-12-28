import Foundation
import SwiftUI
import UniformTypeIdentifiers
import VPhoneStrings

/// What a parameter or a property can hold.
public protocol _IntentValue {
    associatedtype ValueType: _IntentValue = Self
    associatedtype UnwrappedType: _IntentValue = Self
}
extension Optional: _IntentValue where Wrapped: _IntentValue {
    public typealias ValueType = Wrapped.ValueType
    public typealias UnwrappedType = Wrapped.UnwrappedType
}
extension Array: _IntentValue where Element: _IntentValue {
    public typealias ValueType = Element.ValueType
    public typealias UnwrappedType = Self
}
extension Set: _IntentValue where Element: _IntentValue {
    public typealias ValueType = Element.ValueType
    public typealias UnwrappedType = Self
}
extension Never: _IntentValue {}
extension String: _IntentValue {}
extension AttributedString: _IntentValue {}
extension Bool: _IntentValue {}
extension Int: _IntentValue {}
extension Double: _IntentValue {}
extension Date: _IntentValue {}
extension DateComponents: _IntentValue {}
extension Measurement: _IntentValue {}
extension URL: _IntentValue {}

public struct IntentFile: _IntentValue, Hashable, Sendable {
    public let data: Data
    public let filename: String
    public let fileURL: URL?
    public let type: UTType?
    public var removedOnCompletion = false
    public init(data: Data, filename: String, type: UTType? = nil) { (self.data, self.filename, fileURL, self.type) = (data, filename, nil, type) }
    public init(fileURL: URL, filename: String? = nil, type: UTType? = nil) {
        data = (try? Data(contentsOf: fileURL)) ?? Data()
        (self.filename, self.fileURL, self.type) = (filename ?? fileURL.lastPathComponent, fileURL, type)
    }
}

private protocol Nothing { static var nothing: Self { get } }
extension Optional: Nothing { static var nothing: Self { nil } }

extension String {
    public struct IntentInputOptions: Sendable {
        public enum KeyboardType: Sendable { case `default`, asciiCapable, numbersAndPunctuation, URL, numberPad, phonePad, namePhonePad, emailAddress, decimalPad, webSearch, asciiCapableNumberPad }
        public enum CapitalizationType: Sendable { case none, words, sentences, allCharacters }
        public var keyboardType: KeyboardType
        public var capitalizationType: CapitalizationType
        public var multiline, autocorrect, smartQuotes, smartDashes: Bool
        public init(keyboardType: KeyboardType = .asciiCapable, capitalizationType: CapitalizationType = .sentences, multiline: Bool = false,
                    autocorrect: Bool = true, smartQuotes: Bool = true, smartDashes: Bool = true) {
            (self.keyboardType, self.capitalizationType, self.multiline) = (keyboardType, capitalizationType, multiline)
            (self.autocorrect, self.smartQuotes, self.smartDashes) = (autocorrect, smartQuotes, smartDashes)
        }
    }
}
extension Bool {
    public struct IntentDisplayName: Sendable {
        public let `true`, `false`: LocalizedStringResource
        public init(true: LocalizedStringResource, false: LocalizedStringResource) { (self.true, self.false) = (`true`, `false`) }
    }
}
public enum InputConnectionBehavior: Sendable { case `default`, never, connectToPreviousIntentResult }
public struct IntentCollectionSize: ExpressibleByIntegerLiteral, Sendable {
    public init(integerLiteral value: Int) {}
    public init(min: Int, max: Int) {}
    public init(exactly count: Int) {}
}

/// Copies of an intent share its parameters, as on Apple.
@propertyWrapper public final class IntentParameter<Value: _IntentValue & Sendable>: @unchecked Sendable {
    public enum ValueState { case unset, set(Value) }
    public typealias InclusiveRange<Bound: Comparable> = (lowerBound: Bound, upperBound: Bound)
    public enum DoubleControlStyle: Sendable { case stepper, field, slider }
    public enum IntControlStyle: Sendable { case stepper, field }
    public enum DateKind: Sendable { case date, time, dateTime }

    public let title: LocalizedStringResource
    public let defaultValue: Value.UnwrappedType?
    private var stored: Value?

    init(_ title: LocalizedStringResource?, _ defaultValue: Value.UnwrappedType?) {
        self.title = title ?? ""
        self.defaultValue = defaultValue
        stored = defaultValue as? Value
    }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            requestValueDialog: IntentDialog? = nil, requestDisambiguationDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
    public convenience init(description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil, requestValueDialog: IntentDialog? = nil,
                            requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: InputConnectionBehavior = .default) {
        self.init(nil, defaultValue)
    }
    public convenience init<Provider: DynamicOptionsProvider>(
        title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
        requestValueDialog: IntentDialog? = nil, requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: InputConnectionBehavior = .default,
        optionsProvider: Provider) { self.init(title, defaultValue) }
    public convenience init<Query: EntityQuery>(
        title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
        requestValueDialog: IntentDialog? = nil, requestDisambiguationDialog: IntentDialog? = nil, inputConnectionBehavior: InputConnectionBehavior = .default,
        query: Query) where Query.Entity == Value.ValueType { self.init(title, defaultValue) }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            size: IntentCollectionSize, inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }

    public var isOptional: Bool { Value.self is any Nothing.Type }
    public var valueState: ValueState { stored.map { .set($0) } ?? .unset }
    public var projectedValue: IntentParameter { self }
    public var wrappedValue: Value {
        get {
            if let value = stored ?? (Value.self as? any Nothing.Type)?.nothing as? Value { return value }
            fatalError("The intent's parameter \"\(String(localized: title))\" has no value. Set it before you read it.")
        }
        set { stored = newValue }
    }

    public func requestValue(_ dialog: IntentDialog? = nil) async throws -> Value.ValueType { throw unanswered("IntentParameter.requestValue") }
    public func requestValue(_ dialog: IntentDialog? = nil) -> any Error { unanswered("IntentParameter.requestValue") }
    public func needsValueError(_ dialog: IntentDialog? = nil) -> AppIntentError { unanswered("IntentParameter.needsValueError") }
    public func requestDisambiguation(among items: [Value.ValueType], dialog: IntentDialog? = nil) async throws -> Value.ValueType {
        throw unanswered("IntentParameter.requestDisambiguation")
    }
    public func needsDisambiguationError(among items: [Value.ValueType], dialog: IntentDialog? = nil) -> AppIntentError {
        unanswered("IntentParameter.needsDisambiguationError")
    }
    public func requestConfirmation(for item: Value.ValueType, dialog: IntentDialog? = nil) async throws -> Bool {
        throw unanswered("IntentParameter.requestConfirmation")
    }
}
extension IntentParameter where Value.ValueType == String {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            inputOptions: String.IntentInputOptions, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
}
extension IntentParameter where Value.ValueType == Bool {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            displayName: Bool.IntentDisplayName, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
}
extension IntentParameter where Value.ValueType == Double {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            controlStyle: DoubleControlStyle, inclusiveRange: InclusiveRange<Double>? = nil, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            inclusiveRange: InclusiveRange<Double>, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
}
extension IntentParameter where Value.ValueType == Int {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            controlStyle: IntControlStyle, inclusiveRange: InclusiveRange<Int>? = nil, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            inclusiveRange: InclusiveRange<Int>, requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
}
extension IntentParameter where Value.ValueType == Date {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            kind: DateKind, requestValueDialog: IntentDialog? = nil, inputConnectionBehavior: InputConnectionBehavior = .default) {
        self.init(title, defaultValue)
    }
}
extension IntentParameter where Value.ValueType == IntentFile {
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            supportedTypeIdentifiers: [String], requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
    public convenience init(title: LocalizedStringResource, description: LocalizedStringResource? = nil, default defaultValue: Value.UnwrappedType? = nil,
                            supportedContentTypes: [UTType], requestValueDialog: IntentDialog? = nil,
                            inputConnectionBehavior: InputConnectionBehavior = .default) { self.init(title, defaultValue) }
}

@propertyWrapper public final class EntityProperty<Value: _IntentValue & Sendable>: @unchecked Sendable {
    public let title: LocalizedStringResource
    private var stored: Value?
    public init() { title = "" }
    public init(title: LocalizedStringResource? = nil, description: LocalizedStringResource? = nil, authenticationPolicy: IntentAuthenticationPolicy? = nil,
                visibility: IntentVisibility? = nil) { self.title = title ?? "" }
    public var isOptional: Bool { Value.self is any Nothing.Type }
    public var projectedValue: EntityProperty { self }
    public var wrappedValue: Value {
        get {
            if let value = stored ?? (Value.self as? any Nothing.Type)?.nothing as? Value { return value }
            fatalError("The entity's property \"\(String(localized: title))\" has no value. Set it before you read it.")
        }
        set { stored = newValue }
    }
}

// How values are shown in Siri and Shortcuts.
public protocol CustomLocalizedStringResourceConvertible { var localizedStringResource: LocalizedStringResource { get } }
public protocol TypeDisplayRepresentable { static var typeDisplayRepresentation: TypeDisplayRepresentation { get } }
public protocol InstanceDisplayRepresentable: CustomLocalizedStringResourceConvertible { var displayRepresentation: DisplayRepresentation { get } }
extension InstanceDisplayRepresentable { public var localizedStringResource: LocalizedStringResource { displayRepresentation.title } }
public protocol DisplayRepresentable: InstanceDisplayRepresentable, TypeDisplayRepresentable {}
public protocol CaseDisplayRepresentable: CustomLocalizedStringResourceConvertible, CaseIterable, Hashable {
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] { get }
}
extension CaseDisplayRepresentable {
    public var localizedStringResource: LocalizedStringResource { Self.caseDisplayRepresentations[self]?.title ?? "\(String(describing: self))" }
}
public protocol StaticDisplayRepresentable: CaseDisplayRepresentable, TypeDisplayRepresentable {}

public struct TypeDisplayRepresentation: ExpressibleByStringInterpolation, Sendable {
    public var name: LocalizedStringResource
    public var numericFormat: LocalizedStringResource?
    public var synonyms: [LocalizedStringResource]
    public init(name: LocalizedStringResource, numericFormat: LocalizedStringResource? = nil, synonyms: [LocalizedStringResource] = []) {
        (self.name, self.numericFormat, self.synonyms) = (name, numericFormat, synonyms)
    }
    public init(stringLiteral value: String) { self.init(name: LocalizedStringResource(stringLiteral: value)) }
}
public struct DisplayRepresentation: ExpressibleByStringInterpolation, Equatable, Sendable {
    public struct Image: Equatable, Sendable {
        public struct DisplayStyle: Equatable, Sendable {
            let isCircular: Bool
            public static let circular = Self(isCircular: true), `default` = Self(isCircular: false)
        }
        private let source: String
        private let data: Data?
        private let isTemplate: Bool?
        public init(named name: String, isTemplate: Bool? = nil, displayStyle: DisplayStyle = .default) { (source, data, self.isTemplate) = (name, nil, isTemplate) }
        public init(systemName name: String, isTemplate: Bool? = nil) { (source, data, self.isTemplate) = (name, nil, isTemplate) }
        public init(data: Data, isTemplate: Bool? = nil, displayStyle: DisplayStyle = .default) { (source, self.data, self.isTemplate) = ("", data, isTemplate) }
        public init(url: URL, isTemplate: Bool? = nil, displayStyle: DisplayStyle = .default) { (source, data, self.isTemplate) = (url.absoluteString, nil, isTemplate) }
        public init(url: URL, width: Double, height: Double, isTemplate: Bool? = nil, displayStyle: DisplayStyle = .default) {
            self.init(url: url, isTemplate: isTemplate)
        }
    }
    public var title: LocalizedStringResource
    public var subtitle: LocalizedStringResource?
    public var image: Image?
    public var synonyms: [LocalizedStringResource]
    public init(title: LocalizedStringResource, subtitle: LocalizedStringResource? = nil, image: Image? = nil, synonyms: [LocalizedStringResource] = []) {
        (self.title, self.subtitle, self.image, self.synonyms) = (title, subtitle, image, synonyms)
    }
    public init(stringLiteral value: String) { self.init(title: LocalizedStringResource(stringLiteral: value)) }
}
