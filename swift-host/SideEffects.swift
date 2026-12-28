import FoundationEssentials

/// What the app did outside its own screen, such as opening a URL or copying text. The trace lists it, and the
/// check step ["did", kind, value] looks for it among everything since the last action.
@_spi(Resources) @MainActor public enum SideEffects {
    private struct Entry: Encodable {
        let step: Int
        let kind: String
        let value: String
    }

    private static var all: [Entry] = []
    private static var recent = 0
    private static var step = 0

    public static func record(_ kind: String, _ value: String) {
        all.append(Entry(step: step, kind: kind, value: value))
    }

    /// Says once that the host accepted a call but does nothing with it.
    public static func ignore(_ what: String) { once("ignored", what) }

    static func once(_ kind: String, _ what: String) {
        if !all.contains(where: { $0.kind == kind && $0.value == what }) { record(kind, what) }
    }

    static func begin(step: Int) { (recent, self.step) = (all.count, step) }

    /// Why a ["did", kind, value] step fails, or nil if it passes.
    static func missing(_ kind: String, _ value: String) -> String? {
        let done = all[recent...].filter { $0.kind != "ignored" && $0.kind != "reached" }
        if done.contains(where: { $0.kind == kind && $0.value == value }) { return nil }
        return "did \(kind) \(value.debugDescription); since the last action: "
            + (done.isEmpty ? "nothing" : done.map { "\($0.kind) \($0.value.debugDescription)" }.joined(separator: ", "))
    }

    static func json() throws -> String? {
        guard !all.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(all), as: UTF8.self)
    }
}
