import Foundation

/// The stand-ins in web/modules report through this name in both engines. Only apps with one of them link this file.
@_silgen_name("vphone_report") public func reportFromModule(_ call: String, _ note: String) {
    if Thread.isMainThread {
        MainActor.assumeIsolated { SideEffects.reached(call, note) }
    } else {
        DispatchQueue.main.async { SideEffects.reached(call, note) }
    }
}
