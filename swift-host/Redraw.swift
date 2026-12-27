#if VPHONE_HOT
/// Builds the screen after `--hot` loaded new code into the app. Only `explore --live --hot` and the hot preview use it.
extension ViewTree {
    /// Runs every body, because any of them may have new code, and gives every view the values that its parent passes
    /// now. A comparison could keep a value that the old code made.
    func redrawing<T>(_ build: () -> T) -> T {
        let before = rebuildsAll
        (rebuildsAll, isRedrawing) = (true, true)
        defer { (rebuildsAll, isRedrawing) = (before, false) }
        return build()
    }
}

extension Inputs {
    private static var objects: [ObjectIdentifier: [Int]] = [:]

    /// A parent that makes a model for its child makes a new one here, and the values in the old one would be lost.
    static func checkObjects<T>(of old: T, _ new: T) {
        var offsets: [Int] = []
        if let known = objects[ObjectIdentifier(T.self)] { offsets = known } else {
            findObjects(in: T.self, at: 0, &offsets)
            objects[ObjectIdentifier(T.self)] = offsets
        }
        guard !offsets.isEmpty else { return }
        withUnsafeBytes(of: old) { old in
            withUnsafeBytes(of: new) { new in
                for offset in offsets where old.load(fromByteOffset: offset, as: Int.self) != new.load(fromByteOffset: offset, as: Int.self) {
                    reportNewObject(T.self)
                }
            }
        }
    }

    static func isAppClass(_ type: Any.Type) -> Bool {
        type is AnyObject.Type && _typeName(type, qualified: true).hasPrefix("app.")
    }

    static func reportNewObject(_ type: Any.Type) {
        Host.unsupported = "\(type) got a new model object, which would lose the values in the old one."
    }

    /// Finds references to the app's own classes. Library types such as URL hold a new object for an equal value.
    private static func findObjects(in type: Any.Type, at offset: Int, _ found: inout [Int]) {
        if type is any Comparing.Type || type is any Collection.Type { return }
        if let object = (type as? any AnyOptional.Type)?.wrapped ?? type as Any.Type?, object is AnyObject.Type {
            if isAppClass(object) { found.append(offset) }
            return
        }
        for member in members(of: type, at: offset) ?? [] { findObjects(in: member.type, at: member.offset, &found) }
    }
}
#endif
