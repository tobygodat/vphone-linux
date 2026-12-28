@_spi(Reflection) import Swift
import Glibc

typealias Comparison = (UnsafeRawPointer, UnsafeRawPointer) -> Bool

/// A stored value that knows better than its bytes whether a view got the same one again.
@MainActor protocol Comparing {
    func isSame(as other: Self) -> Bool
}

protocol AnyOptional { static var wrapped: Any.Type { get } }
extension Optional: AnyOptional { static var wrapped: Any.Type { Wrapped.self } }

/// Where a view stores its state, and how to tell that its parent passed it the same values as before.
/// Unknown types count as changed unless their bytes are equal. That costs a run of the body, never a stale screen.
@MainActor final class Inputs {
    struct Property {
        let offset: Int
        let attach: (UnsafeRawPointer, AnyObject?, ViewTree) -> AnyObject
        let install: (UnsafeRawPointer) -> Void
        let renew: (UnsafeMutableRawPointer) -> Void
        let isTaken: (UnsafeRawPointer) -> Bool
    }

    private static var known: [ObjectIdentifier: Inputs] = [:]
    private let type: Any.Type
    private(set) var properties: [Property] = []
    /// The app's own dynamic properties. Those inside another come first.
    private var updates: [(offset: Int, run: (UnsafeMutableRawPointer) -> Void)] = []
    private lazy var fields = makeFields()
    private var isKnown = false

    private init(_ type: Any.Type) {
        self.type = type
        find(in: type, at: 0)
    }

    static func of<T>(_ type: T.Type) -> Inputs {
        if let inputs = known[ObjectIdentifier(type)] { return inputs }
        let inputs = Inputs(type)
        known[ObjectIdentifier(type)] = inputs
        return inputs
    }

    /// The first time that two values of a type have other bytes, they count as changed without a look at `==`.
    /// Apple does the same.
    static func isSame<T>(_ a: T, _ b: T) -> Bool { matches(a, b, isFirst: true) }

    /// Both values must be alive, so that equal addresses mean the same object.
    static func matches<T>(_ a: T, _ b: T, isFirst: Bool = false) -> Bool {
        withUnsafeBytes(of: a) { a in
            withUnsafeBytes(of: b) { b in
                guard a.count > 0, memcmp(a.baseAddress!, b.baseAddress!, a.count) != 0 else { return true }
                if _isPOD(T.self) { return false }
                // Only objects of the host differ, such as those of @StateObject.
                if of(T.self).fields.isEmpty { return true }
                if isFirst, !of(T.self).isKnown {
                    of(T.self).isKnown = true
                    return false
                }
                if T.self == String.self {
                    return a.assumingMemoryBound(to: String.self)[0] == b.assumingMemoryBound(to: String.self)[0]
                }
                return of(T.self).fields.allSatisfy {
                    $0.isSame(a.baseAddress! + $0.offset, b.baseAddress! + $0.offset)
                }
            }
        }
    }

    /// Runs the code for each state property of a view, with its address.
    static func forEachProperty<V>(of view: V, _ code: (Int, Property, UnsafeRawPointer) -> Void) {
        let properties = of(V.self).properties
        guard !properties.isEmpty else { return }
        withUnsafeBytes(of: view) { bytes in
            for (index, property) in properties.enumerated() { code(index, property, bytes.baseAddress! + property.offset) }
        }
    }

    /// The view for its body, after the `update` of its dynamic properties.
    static func updated<V>(_ view: V) -> V {
        let updates = of(V.self).updates
        guard !updates.isEmpty else { return view }
        var copy = view
        withUnsafeMutableBytes(of: &copy) { bytes in
            for update in updates { update.run(bytes.baseAddress! + update.offset) }
        }
        return copy
    }

    /// The view for a place of its own: a copy with new state, if another place has or had this one.
    static func unshared<V>(_ view: V) -> V {
        var isTaken = false
        forEachProperty(of: view) { _, property, address in isTaken = isTaken || property.isTaken(address) }
        return isTaken ? fresh(view) : view
    }

    /// A copy with state of its own.
    static func fresh<V>(_ value: V) -> V {
        let properties = of(V.self).properties
        guard !properties.isEmpty else { return value }
        var copy = value
        withUnsafeMutableBytes(of: &copy) { bytes in
            for property in properties { property.renew(bytes.baseAddress! + property.offset) }
        }
        return copy
    }

    /// The stored properties of a struct, or nil when the runtime can't list them all, as for an enum.
    static func members(of type: Any.Type, at offset: Int) -> [(offset: Int, type: Any.Type)]? {
        // Asked for the fields of `any Protocol` or `any Protocol<Value>`, the runtime looks for a value and crashes.
        let kind = unsafeBitCast(type, to: UnsafePointer<UInt>.self).pointee
        guard kind != 0x303, kind != 0x307 else { return nil }
        var members: [(Int, Any.Type)] = []
        let isComplete = _forEachField(of: type) { _, inner, type, _ in
            members.append((offset + inner, type))
            return true
        }
        return isComplete && !members.isEmpty ? members : nil
    }

    private static func isPlain(_ type: Any.Type) -> Bool {
        func visit<T>(_ type: T.Type) -> Bool { _isPOD(type) || type == String.self }
        return _openExistential(type, do: visit)
    }

    private func find(in type: Any.Type, at offset: Int) {
        defer { if let type = type as? any DynamicProperty.Type, !(type is AnyObject.Type) { addUpdate(type, at: offset) } }
        if Self.isPlain(type) { return }
        if let property = type as? any StateProperty.Type { return add(property, at: offset) }
        if type is AnyObject.Type { return }
        for (offset, type) in Self.members(of: type, at: offset) ?? [] { find(in: type, at: offset) }
    }

    private func addUpdate<P: DynamicProperty>(_ type: P.Type, at offset: Int) {
        updates.append((offset, { $0.assumingMemoryBound(to: P.self).pointee.update() }))
    }

    private func add<P: StateProperty>(_ type: P.Type, at offset: Int) {
        properties.append(Property(offset: offset) { $0.assumingMemoryBound(to: P.self).pointee.attach(to: $1, in: $2) }
            install: { $0.assumingMemoryBound(to: P.self).pointee.install() }
            renew: { $0.assumingMemoryBound(to: P.self).pointee = $0.assumingMemoryBound(to: P.self).pointee.fresh() }
            isTaken: { $0.assumingMemoryBound(to: P.self).pointee.isTaken })
    }

    private func makeFields() -> [(offset: Int, isSame: Comparison)] {
        var fields: [(Int, Comparison)] = []
        func visit<T>(_ type: T.Type) { Self.gather(type, at: 0, into: &fields) }
        _openExistential(type, do: visit)
        return fields
    }

    private static func gather<T>(_ type: T.Type, at offset: Int, into fields: inout [(Int, Comparison)]) {
        let size = MemoryLayout<T>.size
        // Weak references look like optional classes here, but are stored differently.
        let isReference = type is AnyObject.Type || (type as? any AnyOptional.Type)?.wrapped is AnyObject.Type
        if size == 0 { return }
        let isProperty = type is AnyObject.Type && type is any StateProperty.Type
        if isProperty && !(type is any Comparing.Type) { return }
        let bytes: Comparison = { memcmp($0, $1, size) == 0 }
        if isReference && !isProperty || _isPOD(type) {
            fields.append((offset, bytes))
        } else if let type = type as? any Comparing.Type {
            fields.append((offset, compare(type, bytes)))
        } else if let type = type as? any Equatable.Type {
            fields.append((offset, equate(type, bytes)))
        } else if let members = members(of: type, at: offset) {
            for (offset, type) in members {
                func visit<U>(_ type: U.Type) { gather(type, at: offset, into: &fields) }
                _openExistential(type, do: visit)
            }
        } else {
            fields.append((offset, bytes))
        }
    }

    private static func equate<T: Equatable>(_ type: T.Type, _ bytes: @escaping Comparison) -> Comparison {
        { bytes($0, $1) || $0.assumingMemoryBound(to: T.self).pointee == $1.assumingMemoryBound(to: T.self).pointee }
    }

    private static func compare<T: Comparing>(_ type: T.Type, _ bytes: @escaping Comparison) -> Comparison {
        { a, b in
            bytes(a, b) || MainActor.assumeIsolated {
                a.assumingMemoryBound(to: T.self).pointee.isSame(as: b.assumingMemoryBound(to: T.self).pointee)
            }
        }
    }
}
