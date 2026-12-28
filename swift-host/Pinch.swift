import FoundationEssentials

/// What two fingers do, from when they went past the least change on. As on iOS, the first change has no speed and later ones
/// have the speed since the one before. The fingers rest before they lift, so the end has none.
@MainActor private func pair<Value>(
    _ step: String, _ hasBegun: @escaping (_ scale: Double, _ degrees: Double) -> Bool,
    _ value: @escaping (_ time: Date, _ scale: Double, _ degrees: Double, _ speed: (scale: Double, degrees: Double), _ anchor: UnitPoint, _ location: CGPoint) -> Value
) -> _Recognizer<Value> {
    _Recognizer(steps: [step], locate: TouchSpot.locate) { play, start in
        guard let spot = play.spot as? TouchSpot, let touch = play.touch(from: start),
              let places = play.pair?.filter({ $0.time > start }).drop(while: { !hasBegun($0.scale, $0.degrees) }), let first = places.first else { return _Moments() }
        let now = play.origin == nil ? Date() : Date(timeIntervalSince1970: 0)
        let location = spot.point(.local, 0, 0), box = spot.box
        let anchor = UnitPoint(x: box.width > 0 ? location.x / box.width : 0, y: box.height > 0 ? location.y / box.height : 0)
        func moment(_ kind: _Moments<Value>.Kind, _ time: Double, _ place: (time: Double, scale: Double, degrees: Double), after last: (time: Double, scale: Double, degrees: Double)) -> _Moments<Value>.Moment {
            let seconds = place.time - last.time
            let speed = seconds > 0 ? (scale: (place.scale - last.scale) / seconds, degrees: (place.degrees - last.degrees) / seconds) : (scale: 0, degrees: 0)
            return .init(time: time, kind: kind, value: value(now.addingTimeInterval(place.time), place.scale, place.degrees, speed, anchor, location))
        }
        let last = places.last ?? first
        return _Moments(moments: zip(places, [first] + places).map { moment(.changed, $0.time, $0, after: $1) }
                        + [moment(touch.cancelled ? .cancelled : .ended, touch.up, last, after: last)], success: (first.time, touch.up))
    }
}

public struct MagnifyGesture: Gesture {
    public typealias Body = Never
    public struct Value: Equatable, Sendable {
        public var time: Date, magnification, velocity: CGFloat, startAnchor: UnitPoint, startLocation: CGPoint
    }
    public var minimumScaleDelta: CGFloat
    public init(minimumScaleDelta: CGFloat = 0.01) { self.minimumScaleDelta = minimumScaleDelta }
    public func _recognizer() -> _Recognizer<Value> {
        pair("pinch") { [minimumScaleDelta] scale, _ in abs(scale - 1) >= minimumScaleDelta && scale != 1 } _: {
            Value(time: $0, magnification: $1, velocity: $3.scale, startAnchor: $4, startLocation: $5)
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
            Value(time: $0, rotation: .degrees($2), velocity: .degrees($3.degrees), startAnchor: $4, startLocation: $5)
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
