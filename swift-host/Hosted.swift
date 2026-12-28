/// Something other than a SwiftUI view that SwiftUI shows, such as a UIKit view. It lasts as long as its place on screen.
/// Only apps that have one link this file.
@_spi(Resources) @MainActor open class Hosted {
    private let drawing = Source()

    public init() {}

    /// The app passed other values, or something that the last update read has changed.
    open func update(_ representable: Any, _ environment: EnvironmentValues) {}
    /// What it looks like now. This runs again after `changed`, without an update.
    open var content: Group { Group([]) }
    open func appear() {}
    open func disappear() {}

    public final func changed() {
        Self.willChange()
        drawing.changed()
    }
    /// What changes from here on moves as `withAnimation` around it says, and what changed before doesn't.
    public static func willChange() {
        #if VPHONE_EVENTUALLY
        Motion.willChange()
        #endif
    }
    /// That of the change which the screen is being built for. Nothing moves unless a check pumps.
    public static var transaction: Transaction {
        #if VPHONE_EVENTUALLY
        Motion.current?.transaction ?? Transaction()
        #else
        Transaction()
        #endif
    }
    fileprivate var drawn: Group {
        drawing.read()
        return content
    }
}

@_spi(Resources) public struct HostedView: View {
    private final class Holder { var hosted: Hosted? }

    /// Never the same twice, so that the body runs whenever the app's view makes this one.
    private final class Turn {
        let representable: Any
        let make: (EnvironmentValues) -> Hosted
        init(_ representable: Any, _ make: @escaping (EnvironmentValues) -> Hosted) { (self.representable, self.make) = (representable, make) }
    }

    private let turn: Turn
    @State private var holder = Holder()
    @Environment(\.self) private var environment

    public init(_ representable: Any, make: @escaping (EnvironmentValues) -> Hosted) {
        turn = Turn(representable, make)
    }

    public var body: Group {
        let hosted = holder.hosted ?? turn.make(environment)
        holder.hosted = hosted
        hosted.update(turn.representable, environment)
        return Group { tree in
            #if VPHONE_HOT
            if tree.isRedrawing { Host.unsupported = "A UIKit view on this screen would keep what the old code made." }
            #endif
            return tree.report { tree.render(hosted.drawn) } as: { Report(appear: hosted.appear, disappear: hosted.disappear) }
        }
    }
}

extension View {
    /// Keeps the view at its own size along an axis, unless it may grow or shrink there to what it is offered.
    /// Checks find its text or control in the whole view if `isElement`.
    @_spi(Resources) public func ownSize(
        grows: (width: Bool, height: Bool), shrinks: (width: Bool, height: Bool), isElement: Bool
    ) -> Group {
        modify { $0.order(.own(grows: grows, shrinks: shrinks, isElement: isElement)) }
    }

    /// Takes all the room there is, and puts the anchor of the view at a fraction of it. The size is a fraction as well,
    /// or the view's own.
    @_spi(Resources) public func spot(_ point: UnitPoint, anchor: UnitPoint, size: (width: Double, height: Double)?) -> Group {
        effect("spot", [point.x, point.y, anchor.x, anchor.y] + (size.map { [$0.width, $0.height] } ?? []))
    }

    /// Lets a check type into a text that is not a `TextField`.
    @_spi(Resources) public func editing(_ enter: @escaping (String) -> Void) -> Group { modify { $0.enter = enter } }
}

extension SideEffects {
    /// Says once that the app reached something the host has no real one of, and what the app got instead.
    @_spi(Resources) public static func reached(_ call: String, _ note: String) { once("reached", "\(call): \(note)") }
}
