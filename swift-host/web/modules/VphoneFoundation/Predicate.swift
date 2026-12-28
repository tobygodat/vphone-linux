import Foundation
import WebCoreData

extension Foundation.NSPredicate {
    public convenience init(format: String, _ arguments: CVarArg...) {
        let predicate = WebCoreData.NSPredicate(format: format, argumentArray: arguments)
        self.init { object, bindings in
            predicate.evaluate(with: object, substitutionVariables: bindings)
        }
    }
}
