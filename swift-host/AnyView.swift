/// A view of any type. A view of another type in its place starts over with state of its own, as on Apple.
public struct AnyView: View, Primitive {
    public let body: Group
    public init<V: View>(_ view: V) {
        let group = view.group
        body = Group { $0.render(group, id: ObjectIdentifier(V.self)) }
    }
    public init<V: View>(erasing view: V) { self.init(view) }
}
