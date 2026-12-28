import Foundation
import SwiftUI

// `Text("\(date, formatter: day)")`. In a file of its own, so that other apps don't link full Foundation for it.
extension LocalizedStringKey.StringInterpolation {
    public mutating func appendInterpolation<Subject>(_ subject: Subject, formatter: Formatter) {
        appendInterpolation(formatter.string(for: subject) ?? "")
    }
}
