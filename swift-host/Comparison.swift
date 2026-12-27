@_spi(Reflection) import Swift
import Glibc

typealias Comparison = (UnsafeRawPointer, UnsafeRawPointer) -> Bool

/// A stored value that knows better than its bytes whether a view got the same one again.
@MainActor protocol Comparing {
    func isSame(as other: Self) -> Bool
}

private protocol AnyOptional { static var wrapped: Any.Type { get } }
extension Optional: AnyOptional { static var wrapped: Any.Type { Wrapped.self } }

/// Where a view stores its state, and how to tell that its parent passed it the same values as before.
/// Unknown types count as changed unless their bytes are equal. That costs a run of the body, never a stale screen.
@MainActor final class Inputs {
    struct Property {
        let offset: Int
        let attach: (UnsafeRawPointer, AnyObject?, ViewTree) -> AnyObject
    }

    private static var known: [ObjectIdentifier: Inputs] = [:]
    private(set) var properties: [Property] = []
    private var fields: [(offset: Int, isSame: Comparison)] = []

    static func of<T>(_ type: T.Type) -> Inputs {
        if let shape = known[ObjectIdentifier(type)] { return shape }
        let shape = Inputs()
        shape.gather(type, at: 0)
        known[ObjectIdentifier(type)] = shape
        return shape
    }

    /// Both values must be alive, so that equal addresses mean the same object.
    func isSame<T>(_ a: T, _ b: T) -> Bool {
        withUnsafeBytes(of: a) { a in
            withUnsafeBytes(of: b) { b in
                guard let a = a.baseAddress, let b = b.baseAddress else { return true }
                return fields.allSatisfy { $0.isSame(a + $0.offset, b + $0.offset) }
            }
        }
    }

    private func gather<T>(_ type: T.Type, at offset: Int) {
        if let property = type as? any StateProperty.Type {
            add(property, at: offset)
            if type is AnyObject.Type { return }
        }
        let size = MemoryLayout<T>.size
        guard size > 0 else { return }
        let bytes: Comparison = { memcmp($0, $1, size) == 0 }
        // Weak references look like optional classes here, but are stored differently.
        let isReference = type is AnyObject.Type || (type as? any AnyOptional.Type)?.wrapped is AnyObject.Type
        if isReference || _isPOD(type) {
            fields.append((offset, bytes))
        } else if let type = type as? any Comparing.Type {
            fields.append((offset, Self.compare(type, bytes)))
        } else if let type = type as? any Equatable.Type {
            fields.append((offset, Self.equate(type, bytes)))
        } else {
            let (before, count) = (fields.count, properties.count)
            guard gatherFields(of: type, at: offset) else {
                fields.removeSubrange(before...)
                properties.removeSubrange(count...)
                return fields.append((offset, bytes))
            }
        }
    }

    private func gatherFields(of type: Any.Type, at offset: Int) -> Bool {
        var fields: [(Int, Any.Type)] = []
        // For an enum it finds no fields and still succeeds.
        guard _MetadataKind(type) == .struct, _forEachField(of: type, body: { _, inner, type, _ in
            fields.append((offset + inner, type))
            return true
        }), !fields.isEmpty else { return false }
        for (offset, type) in fields {
            func visit<T>(_ type: T.Type) { gather(type, at: offset) }
            _openExistential(type, do: visit)
        }
        return true
    }

    private func add<P: StateProperty>(_ type: P.Type, at offset: Int) {
        properties.append(Property(offset: offset) { $0.assumingMemoryBound(to: P.self).pointee.attach(to: $1, in: $2) })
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
