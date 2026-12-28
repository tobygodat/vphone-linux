/// In a file of its own, so that an app without angles that move does not link it.
extension Angle: Animatable {
    public var animatableData: Double { get { degrees } set { degrees = newValue } }
}
