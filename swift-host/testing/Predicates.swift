import CoreData
import Foundation
import XCTest

/// Foundation on Linux can't read a predicate's format. The host's Core Data can.
extension Foundation.NSPredicate {
    nonisolated convenience init(format: String, _ arguments: CVarArg...) { self.init(format: format, argumentArray: arguments) }
    nonisolated convenience init(format: String, argumentArray arguments: [Any]?) {
        nonisolated(unsafe) let predicate = CoreData.NSPredicate(format: format, argumentArray: arguments)
        self.init { object, _ in predicate.evaluate(with: (object as? XCUIElement)?.attributes ?? object) }
    }
}
