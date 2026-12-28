import FoundationEssentials

/// What two fingers do, from when they went past the least change on.
@MainActor private func pair<Value>(
    _ step: String, _ hasBegun: @escaping (_ scale: Double, _ degrees: Double) -> Bool,
    _ value: @escaping (_ time: Date, _ scale: Double, _ degrees: Double, _ anchor: UnitPoint, _ location: CGPoint) -> Value
) -> _Recognizer<Value> {
    _Recognizer(steps: [step], locate: TouchSpot.locate) { play, start in
        guard let spot = play.spot as? TouchSpot, let touch = play.touch(from: start),
              let places = play.pair?.filter({ $0.time > start }).drop(while: { !hasBegun($0.scale, $0.degrees) }), let first = places.first else { return _Moments() }
        let now = play.origin == nil ? Date() : Date(timeIntervalSince1970: 0)
        let location = spot.point(.local, 0, 0), box = spot.box
        let anchor = UnitPoint(x: box.width > 0 ? location.x / box.width : 0, y: box.height > 0 ? location.y / box.height : 0)
        let values = places.map { value(now.addingTimeInterval($0.time), $0.scale, $0.degrees, anchor, location) }
        return _Moments(moments: zip(places, values).map { .init(time: $0.time, kind: .changed, value: $1) }
                        + [.init(time: touch.up, kind: touch.cancelled ? .cancelled : .ended, value: values.last)], success: (first.time, touch.up))
    }
}

/// The fingers rest before they lift, so the velocity is zero.
public struct MagnifyGesture: Gesture {
    public typealias Body = Never
    public struct Value: Equatable, Sendable {
        public var time: Date, magnification, velocity: CGFloat, startAnchor: UnitPoint, startLocation: CGPoint
    }
    public var minimumScaleDelta: CGFloat
    public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
    public func _recognizer() -> _Recognizer<Value> {
        pair("pinch") { [minimumScaleDelta] scale, _ in abs(scale - 1) >= minimumScaleDelta && scale != 1 } _: {
            Value(time: $0, magnification: $1, velocity: 0, startAnchor: $3, startLocation: $4)
        }
    }
}

public struct RotateGesture: Gesture {
    public typealias Body = Never
    public struct Value: Equatable, Sendable {
        public var time: Date, rotation, velocity: Angle, startAnchor: UnitPoint, startLocation: CGPoint
    }
    public var minimumAngleDelta: Angle
    public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
    public func _recognizer() -> _Recognizer<Value> {
        pair("rotate") { [minimumAngleDelta] _, degrees in abs(degrees) >= minimumAngleDelta.degrees && degrees != 0 } _: {
            Value(time: $0, rotation: .degrees($2), velocity: .zero, startAnchor: $3, startLocation: $4)
        }
    }
}

public struct MagnificationGesture: Gesture {
    public var minimumScaleDelta: CGFloat
    public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
    public var body: _ChangedGesture<MagnifyGesture, CGFloat> { MagnifyGesture(minimumScaleDelta: minimumScaleDelta).map(\.magnification) }
}

public struct RotationGesture: Gesture {
    public var minimumAngleDelta: Angle
    public init(minimumAngleDelta: Angle = .degrees(1)) { self.minimumAngleDelta = minimumAngleDelta }
    public var body: _ChangedGesture<RotateGesture, Angle> { RotateGesture(minimumAngleDelta: minimumAngleDelta).map(\.rotation) }
}
