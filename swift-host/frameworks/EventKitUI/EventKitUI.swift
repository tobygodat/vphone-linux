@_exported import EventKit
@_exported import UIKit
@_spi(Resources) import SwiftUI
@_spi(Resources) import UIKit

public enum EKEventEditViewAction: Int, Sendable { case canceled, saved, deleted }
@preconcurrency @MainActor public protocol EKEventEditViewDelegate: NSObjectProtocol {
    func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction)
    func eventEditViewControllerDefaultCalendar(forNewEvents controller: EKEventEditViewController) -> EKCalendar
}
extension EKEventEditViewDelegate {
    public func eventEditViewControllerDefaultCalendar(forNewEvents controller: EKEventEditViewController) -> EKCalendar {
        EKCalendar(for: .event, eventStore: controller.eventStore)
    }
}

/// Names the event. Cancel tells the delegate, which closes the editor.
open class EKEventEditViewController: _PlaceholderController {
    open weak var editViewDelegate: (any EKEventEditViewDelegate)?
    open var eventStore: EKEventStore! = EKEventStore()
    open var event: EKEvent? { didSet { placeholder.detail = event?.title ?? "" } }

    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "New Event"
        placeholder.button = ("Cancel", { [unowned self] in cancelEditing() })
    }
    open func cancelEditing() { editViewDelegate?.eventEditViewController(self, didCompleteWith: .canceled) }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("EKEventEditViewController", "a placeholder names the event, which can't be edited or saved")
    }
}

public enum EKEventViewAction: Int, Sendable { case done, responded, deleted }
@preconcurrency @MainActor public protocol EKEventViewDelegate: NSObjectProtocol {
    func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction)
}
/// Names the event. Done tells the delegate, which closes the viewer.
open class EKEventViewController: _PlaceholderController {
    open weak var delegate: (any EKEventViewDelegate)?
    open var event: EKEvent! { didSet { placeholder.detail = event?.title ?? "" } }
    open var allowsEditing = true
    open var allowsCalendarPreview = false

    open override func viewDidLoad() {
        super.viewDidLoad()
        placeholder.name = "Event"
        placeholder.button = ("Done", { [unowned self] in delegate?.eventViewController(self, didCompleteWith: .done) })
    }
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        SideEffects.reached("EKEventViewController", "a placeholder names the event")
    }
}
