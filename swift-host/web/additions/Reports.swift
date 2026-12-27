import Foundation

private let lock = NSLock()
nonisolated(unsafe) private var found: [String] = []

/// The stand-in calls the app has reached, in order, each once.
@_silgen_name("vphone_reports") public func _vphoneReports() -> [String] { lock.withLock { found } }

@_silgen_name("vphone_report") public func _vphoneReport(_ call: String, _ note: String) {
    let text = "\(call): \(note)"
    let new = lock.withLock {
        if found.contains(text) { return false }
        found.append(text)
        return true
    }
    // The app may stop before its trace is written.
    if new { FileHandle.standardError.write(Data("vphone: \(text)\n".utf8)) }
}
