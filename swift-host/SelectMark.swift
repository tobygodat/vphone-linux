/// Whether the text inside can be selected. In a file of its own, so that the modifiers in Input.swift don't bring Touch.swift along.
final class SelectMark: PlaceMark {
    let isOn: Bool
    init(_ isOn: Bool) { self.isOn = isOn }
}
