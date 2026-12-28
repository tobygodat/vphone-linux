import Foundation
@_spi(Resources) import SwiftUI

/// What the person has answered: nothing until the app asks, and then no.
private final class Answers: @unchecked Sendable {
    static let shared = Answers()
    private let lock = NSLock()
    private var refused: Set<EKEntityType> = []
    func status(_ type: EKEntityType) -> EKAuthorizationStatus { lock.withLock { refused.contains(type) ? .denied : .notDetermined } }
    func refuse(_ type: EKEntityType) {
        _ = lock.withLock { refused.insert(type) }
        let say: @MainActor @Sendable () -> Void = { SideEffects.reached("EKEventStore", "access to calendars and reminders is refused") }
        if Thread.isMainThread { MainActor.assumeIsolated(say) } else { DispatchQueue.main.async(execute: say) }
    }
}

/// The person's calendars, to which every app is refused access.
open class EKEventStore: NSObject, @unchecked Sendable {
    public override init() { super.init() }

    open class func authorizationStatus(for entityType: EKEntityType) -> EKAuthorizationStatus { Answers.shared.status(entityType) }

    /// The answer comes after the call, away from the main thread.
    private func ask(_ type: EKEntityType, _ completion: @escaping EKEventStoreRequestAccessCompletionHandler) {
        Answers.shared.refuse(type)
        DispatchQueue.global().async { completion(false, nil) }
    }
    open func requestFullAccessToEvents(completion: @escaping EKEventStoreRequestAccessCompletionHandler) { ask(.event, completion) }
    open func requestWriteOnlyAccessToEvents(completion: @escaping EKEventStoreRequestAccessCompletionHandler) { ask(.event, completion) }
    open func requestFullAccessToReminders(completion: @escaping EKEventStoreRequestAccessCompletionHandler) { ask(.reminder, completion) }
    open func requestAccess(to entityType: EKEntityType, completion: @escaping EKEventStoreRequestAccessCompletionHandler) { ask(entityType, completion) }
    open func requestFullAccessToEvents() async throws -> Bool { try await requestAccess(to: .event) }
    open func requestWriteOnlyAccessToEvents() async throws -> Bool { try await requestAccess(to: .event) }
    open func requestFullAccessToReminders() async throws -> Bool { try await requestAccess(to: .reminder) }
    open func requestAccess(to entityType: EKEntityType) async throws -> Bool {
        Answers.shared.refuse(entityType)
        return false
    }

    /// The calendar new events go to: none without access.
    open var defaultCalendarForNewEvents: EKCalendar? { nil }
    /// The calendars holding entities of a type: none without access.
    open func calendars(for entityType: EKEntityType) -> [EKCalendar] { [] }
    /// The calendar with this identifier: none without access.
    open func calendar(withIdentifier identifier: String) -> EKCalendar? { nil }
    /// The accounts holding calendars: none.
    open var sources: [EKSource] { [] }
    /// The source with this identifier: none.
    open func source(withIdentifier identifier: String) -> EKSource? { nil }

    /// Saves a calendar: without access it throws, as the store does on a device.
    open func saveCalendar(_ calendar: EKCalendar, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }
    /// Removes a calendar: without access it throws.
    open func removeCalendar(_ calendar: EKCalendar, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }

    /// Saves an event: without access it throws, as the store does on a device.
    open func save(_ event: EKEvent, span: EKSpan) throws { throw EKError(.eventStoreNotAuthorized) }
    open func save(_ event: EKEvent, span: EKSpan, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }
    /// Removes an event: without access it throws.
    open func remove(_ event: EKEvent, span: EKSpan) throws { throw EKError(.eventStoreNotAuthorized) }
    open func remove(_ event: EKEvent, span: EKSpan, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }
    /// Writes pending changes: there are none.
    open func commit() throws {}

    /// The event with this identifier: none without access.
    open func event(withIdentifier identifier: String) -> EKEvent? { nil }

    /// A query for the events between two dates in some calendars (all of them when nil). The
    /// store holds none without access, so the query matches nothing.
    open func predicateForEvents(withStart startDate: Date, end endDate: Date, calendars: [EKCalendar]?) -> NSPredicate {
        NSPredicate(value: false)
    }
    /// The events a query matches: none without access, as a device answers a denied app.
    open func events(matching predicate: NSPredicate) -> [EKEvent] { [] }
    /// Calls `block` for each event a query matches: never without access.
    open func enumerateEvents(matching predicate: NSPredicate, using block: (EKEvent, UnsafeMutablePointer<ObjCBool>) -> Void) {}

    // MARK: Reminders

    /// The calendar new reminders go to: none without access.
    open func defaultCalendarForNewReminders() -> EKCalendar? { nil }
    /// Saves a reminder: without access it throws, as the store does on a device.
    open func save(_ reminder: EKReminder, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }
    /// Removes a reminder: without access it throws.
    open func remove(_ reminder: EKReminder, commit: Bool) throws { throw EKError(.eventStoreNotAuthorized) }
    /// A query for the reminders in some calendars (all of them when nil): it matches nothing here.
    open func predicateForReminders(in calendars: [EKCalendar]?) -> NSPredicate { NSPredicate(value: false) }
    /// A query for the reminders not yet done that fall due between two dates (either end open when nil).
    open func predicateForIncompleteReminders(withDueDateStarting startDate: Date?, ending endDate: Date?,
                                              calendars: [EKCalendar]?) -> NSPredicate { NSPredicate(value: false) }
    /// A query for the reminders done between two dates (either end open when nil).
    open func predicateForCompletedReminders(withCompletionDateStarting startDate: Date?, ending endDate: Date?,
                                             calendars: [EKCalendar]?) -> NSPredicate { NSPredicate(value: false) }
    /// Fetches the reminders a query matches and calls `completion` with them: none without access.
    /// Returns a token `cancelFetchRequest(_:)` takes.
    @discardableResult
    open func fetchReminders(matching predicate: NSPredicate, completion: @escaping ([EKReminder]?) -> Void) -> Any {
        completion([])
        return UUID().uuidString
    }
    /// Cancels a reminder fetch: the fetch here is already over.
    open func cancelFetchRequest(_ fetchIdentifier: Any) {}

    // MARK: Items and the store

    /// The event or reminder with this identifier: none without access.
    open func calendarItem(withIdentifier identifier: String) -> EKCalendarItem? { nil }
    /// The events and reminders with this server identifier: none without access.
    open func calendarItems(withExternalIdentifier externalIdentifier: String) -> [EKCalendarItem] { [] }
    /// The identifier of the store: one per launch.
    open var eventStoreIdentifier: String { EKEventStore._identifier }
    private static let _identifier = UUID().uuidString
    /// The accounts another person shares calendars from: none.
    open var delegateSources: [EKSource] { [] }
    /// A store limited to some sources: as empty as any other here.
    public convenience init(sources: [EKSource]) { self.init() }
    /// Drops unsaved changes and reloads: there are none.
    open func reset() {}
    /// Asks the accounts to sync: there are none.
    open func refreshSourcesIfNecessary() {}
}
