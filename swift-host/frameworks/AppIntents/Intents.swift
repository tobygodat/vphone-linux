@_exported import Foundation
@_exported import Observation
@_spi(Resources) import SwiftUI
import VPhoneStrings

/// Says that a call needs Siri, Shortcuts or another part of the system that is not here.
func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}

public protocol PersistentlyIdentifiable { static var persistentIdentifier: String { get } }
extension PersistentlyIdentifiable { public static var persistentIdentifier: String { "\(Self.self)" } }

/// Nothing outside the app runs an intent here. It runs when the app calls `perform` or shows it in a button or a toggle.
public protocol AppIntent: PersistentlyIdentifiable, _SupportsAppDependencies, Sendable {
    associatedtype PerformResult: IntentResult
    associatedtype SummaryContent: ParameterSummary
    static var title: LocalizedStringResource { get }
    static var description: IntentDescription? { get }
    static var openAppWhenRun: Bool { get }
    static var supportedModes: IntentModes { get }
    static var authenticationPolicy: IntentAuthenticationPolicy { get }
    static var isDiscoverable: Bool { get }
    @ParameterSummaryBuilder<Self> static var parameterSummary: SummaryContent { get }
    func perform() async throws -> PerformResult
    init()
}
extension AppIntent {
    public typealias Parameter = IntentParameter
    public typealias Summary = IntentParameterSummary<Self>
    public typealias When = ParameterSummaryWhenCondition
    public typealias Switch<Value: _IntentValue, CaseCondition: _ParameterSummarySwitchCase> = ParameterSummarySwitchCondition<Self, Value, CaseCondition>
    public typealias Case = ParameterSummaryCaseCondition
    public typealias DefaultCase = ParameterSummaryDefaultCaseCondition
    public typealias Option = IntentChoiceOption

    public static var description: IntentDescription? { nil }
    public static var openAppWhenRun: Bool { false }
    public static var supportedModes: IntentModes { .background }
    public static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    public static var isDiscoverable: Bool { true }
    public static var parameterSummary: some ParameterSummary { IntentParameterSummary<Self>() }

    @discardableResult public func callAsFunction(donate: Bool = true) async throws -> PerformResult.Value? { try await perform().value }

    @discardableResult public func donate() -> IntentDonationIdentifier {
        reached("AppIntent.donate", "there is no Siri to learn from it")
        return IntentDonationIdentifier()
    }
    @discardableResult public func donate() async throws -> IntentDonationIdentifier { gave() }
    @discardableResult public func donate(result: some IntentResult) -> IntentDonationIdentifier { gave() }
    @discardableResult public func donate(result: some IntentResult) async throws -> IntentDonationIdentifier { gave() }
    private func gave() -> IntentDonationIdentifier { donate() }

    public func requestConfirmation() async throws { throw unanswered("AppIntent.requestConfirmation") }
    public func requestConfirmation(conditions: ConfirmationConditions = [], actionName: ConfirmationActionName = .continue, dialog: IntentDialog) async throws {
        throw unanswered("AppIntent.requestConfirmation")
    }
    public func requestConfirmation(result: some IntentResult, confirmationActionName: ConfirmationActionName = .continue, showPrompt: Bool = true) async throws {
        throw unanswered("AppIntent.requestConfirmation")
    }
    public func requestConfirmation(conditions: ConfirmationConditions = [], actionName: ConfirmationActionName = .continue, dialog: IntentDialog? = nil,
                                    showDialogAsPrompt: Bool = true, @ViewBuilder content: () -> Group) async throws {
        throw unanswered("AppIntent.requestConfirmation")
    }
    public func requestChoice(between options: [IntentChoiceOption], dialog: IntentDialog? = nil) async throws -> IntentChoiceOption {
        throw unanswered("AppIntent.requestChoice")
    }
    /// The app is always in front here.
    public func continueInForeground(_ dialog: IntentDialog? = nil, alwaysConfirm: Bool = true) async throws {}
    public func needsToContinueInForegroundError(_ dialog: IntentDialog? = nil, alwaysConfirm: Bool = true) -> AppIntentError { .foreground }
}

func unanswered(_ call: String) -> AppIntentError {
    reached(call, "nobody can answer, because there is no Siri or Shortcuts")
    return .unanswered
}

public struct AppIntentError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public static var restartPerform: Self { Self(description: "restartPerform") }
    static let unanswered = Self(description: "There is no Siri or Shortcuts to ask the person."), foreground = Self(description: "The intent needs the app in front.")
}

public protocol SystemIntent: AppIntent {}
public protocol AudioPlaybackIntent: SystemIntent {}
public protocol AudioStartingIntent: SystemIntent {}
public protocol AudioRecordingIntent: SystemIntent {}
public protocol LiveActivityIntent: SystemIntent {}
public protocol LiveActivityStartingIntent: SystemIntent {}
public protocol StartWorkoutIntent: SystemIntent, InstanceDisplayRepresentable {
    associatedtype WorkoutStyle: AppValue
    var workoutStyle: WorkoutStyle { get set }
    static var suggestedWorkouts: [Self] { get }
}
public protocol PauseWorkoutIntent: SystemIntent {}
public protocol ResumeWorkoutIntent: SystemIntent {}
public protocol ForegroundContinuableIntent: AppIntent {}
public protocol SetValueIntent<ValueType>: AppIntent {
    associatedtype ValueType: _IntentValue
    var value: ValueType { get set }
}
public protocol OpenIntent: SystemIntent {
    associatedtype Value: AppValue
    var target: Value { get set }
}
extension OpenIntent {
    public static var openAppWhenRun: Bool { true }
    public func perform() async throws -> some IntentResult { .result() }
}
public protocol DeleteIntent: SystemIntent {
    associatedtype Entity: AppEntity
    var entities: [Entity] { get }
}
/// A widget or a control reads it. There are none here, so it never runs.
public protocol WidgetConfigurationIntent: AppIntent {}
extension WidgetConfigurationIntent { public func perform() async throws -> Never { fatalError("A widget's configuration can't be performed.") } }
public protocol ControlConfigurationIntent: AppIntent {}
extension ControlConfigurationIntent { public func perform() async throws -> Never { fatalError("A control's configuration can't be performed.") } }

public protocol ProgressReportingIntent: AppIntent {}
private let shownProgress = Progress(totalUnitCount: 0)
extension ProgressReportingIntent { public var progress: Progress { shownProgress } }

public protocol SetFocusFilterIntent: AppIntent, InstanceDisplayRepresentable {
    var appContext: FocusFilterAppContext { get }
    static func suggestedFocusFilters(for context: FocusFilterSuggestionContext) async -> [Self]
}
extension SetFocusFilterIntent {
    public var appContext: FocusFilterAppContext { FocusFilterAppContext() }
    public static func suggestedFocusFilters(for context: FocusFilterSuggestionContext) async -> [Self] { [] }
    public static func invalidateFocusFilterAppContext() {}
    /// No Focus is ever on.
    public static var current: Self {
        get async throws {
            reached("SetFocusFilterIntent.current", "no Focus is ever on")
            throw SetFocusFilterIntentError.notFound
        }
    }
}
public enum SetFocusFilterIntentError: LocalizedError, Equatable { case notFound, missingParameterValue }
public struct FocusFilterSuggestionContext {}
public struct FocusFilterAppContext {
    public let notificationFilterPredicate: NSPredicate?
    public let targetContentIdentifierPrefix: String?
    public init(notificationFilterPredicate: NSPredicate? = nil, targetContentIdentifierPrefix: String? = nil) {
        (self.notificationFilterPredicate, self.targetContentIdentifierPrefix) = (notificationFilterPredicate, targetContentIdentifierPrefix)
    }
}

/// Opens a link, as `openURL` does. A check sees it as ["did", "open", "https://…"].
public struct OpenURLIntent: SystemIntent {
    public static let title: LocalizedStringResource = "Open URL"
    @Parameter(title: "URL") public var url: URL
    public init() {}
    public init(_ url: URL) { self.url = url }
    @MainActor public func perform() async throws -> some IntentResult {
        SideEffects.record("open", url.absoluteString)
        return .result()
    }
}

public struct IntentDescription: ExpressibleByStringLiteral, Sendable {
    public var descriptionText: LocalizedStringResource
    public var categoryName: LocalizedStringResource?
    public var searchKeywords: [LocalizedStringResource]
    public var resultValueName: LocalizedStringResource?
    public init(_ descriptionText: LocalizedStringResource, categoryName: LocalizedStringResource? = nil, searchKeywords: [LocalizedStringResource] = [],
                resultValueName: LocalizedStringResource? = nil) {
        (self.descriptionText, self.categoryName, self.searchKeywords, self.resultValueName) = (descriptionText, categoryName, searchKeywords, resultValueName)
    }
    public init(stringLiteral value: String) { self.init(LocalizedStringResource(stringLiteral: value)) }
}

public enum IntentAuthenticationPolicy: Sendable { case alwaysAllowed, requiresAuthentication, requiresLocalDeviceAuthentication }
public struct IntentVisibility: Hashable, Sendable {
    let isInternal: Bool
    public static let `default` = Self(isInternal: false), `internal` = Self(isInternal: true)
}
public struct IntentModes: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public struct ForegroundMode: Hashable, Sendable {
        let bit: Int
        public static let immediate = Self(bit: 2), deferred = Self(bit: 4), dynamic = Self(bit: 8)
    }
    public static let background = Self(rawValue: 1), foreground = Self(rawValue: 2)
    public static func foreground(_ mode: ForegroundMode) -> Self { Self(rawValue: mode.bit) }
}
public struct ConfirmationConditions: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
}
public struct ConfirmationActionName: Sendable {
    public static let add = Self(), addData = Self(), book = Self(), buy = Self(), call = Self(), checkIn = Self(), `continue` = Self(), create = Self()
    public static let `do` = Self(), download = Self(), filter = Self(), find = Self(), get = Self(), go = Self(), log = Self(), open = Self(), order = Self()
    public static let pay = Self(), play = Self(), playSound = Self(), post = Self(), request = Self(), run = Self(), search = Self(), send = Self()
    public static let set = Self(), share = Self(), start = Self(), startNavigation = Self(), toggle = Self(), turnOff = Self(), turnOn = Self(), view = Self()
    public static func custom(acceptLabel: LocalizedStringResource, acceptAlternatives: [LocalizedStringResource], denyLabel: LocalizedStringResource,
                              denyAlternatives: [LocalizedStringResource], destructive: Bool = false) -> Self { Self() }
}
public struct IntentChoiceOption: Equatable, Sendable {
    public struct Style: Hashable, Sendable {
        let name: String
        public static let cancel = Self(name: "cancel"), destructive = Self(name: "destructive"), `default` = Self(name: "default")
    }
    public let title: LocalizedStringResource
    public let style: Style
    public init(title: LocalizedStringResource, style: Style = .default) { (self.title, self.style) = (title, style) }
    public static var cancel: Self { Self(title: "Cancel", style: .cancel) }
}

public struct IntentDonationIdentifier: Hashable, Codable, Sendable {
    private let id: UUID
    init() { id = UUID() }
}
public final class IntentDonationManager: Sendable {
    public static let shared = IntentDonationManager()
    @discardableResult public func donate(intent: some AppIntent) -> IntentDonationIdentifier { intent.donate() }
    @discardableResult public func donate(intent: some AppIntent) async throws -> IntentDonationIdentifier { try await intent.donate() }
}

// What an intent takes from the app, with @Dependency.
public protocol _SupportsAppDependencies {}
extension _SupportsAppDependencies { public typealias Dependency = AppDependency }
public final class AppDependencyManager: @unchecked Sendable {
    public static let shared = AppDependencyManager()
    private let lock = NSRecursiveLock()
    private var made: [AnyHashable: Any] = [:]
    private var makers: [AnyHashable: () -> Any] = [:]
    public init() {}

    static func name<Value>(_ key: AnyHashable?, _: Value.Type) -> AnyHashable { key ?? AnyHashable(ObjectIdentifier(Value.self)) }
    public func add<Dependency: Sendable>(key: AnyHashable? = nil, dependency: @autoclosure @escaping @Sendable () -> Dependency) {
        lock.lock()
        defer { lock.unlock() }
        let name = Self.name(key, Dependency.self)
        (makers[name], made[name]) = (dependency, nil)
    }
    func value(_ name: AnyHashable) -> Any? {
        lock.lock()
        defer { lock.unlock() }
        if made[name] == nil { made[name] = makers[name]?() }
        return made[name]
    }
}
@propertyWrapper public final class AppDependency<Value: Sendable>: @unchecked Sendable {
    private let name: AnyHashable
    private let manager: AppDependencyManager
    private let fallback: (() -> Value)?
    private var own: Value?
    init(_ key: AnyHashable?, _ manager: AppDependencyManager, _ fallback: (() -> Value)?) {
        (name, self.manager, self.fallback) = (AppDependencyManager.name(key, Value.self), manager, fallback)
    }
    public convenience init(key: AnyHashable? = nil, manager: AppDependencyManager = .shared) { self.init(key, manager, nil) }
    public convenience init(key: AnyHashable? = nil, manager: AppDependencyManager = .shared, default fallback: @autoclosure @escaping () -> Value) {
        self.init(key, manager, fallback)
    }
    public var projectedValue: AppDependency { self }
    public var wrappedValue: Value {
        get {
            if let value = own ?? manager.value(name) as? Value ?? fallback?() { return value }
            fatalError("No dependency of type \(Value.self) was added to AppDependencyManager.")
        }
        set { own = newValue }
    }
}
public protocol AppIntentsPackage { static var includedPackages: [any AppIntentsPackage.Type] { get } }
extension AppIntentsPackage { public static var includedPackages: [any AppIntentsPackage.Type] { [] } }
