@_spi(Resources) import SwiftUI

/// Drawn as SwiftUI's slider.
open class UISlider: UIControl {
    private var number: Float = 0
    open var value: Float {
        get { number }
        set { number = min(max(newValue, minimumValue), max(minimumValue, maximumValue)); changed() }
    }
    open var minimumValue: Float = 0 { didSet { value = number } }
    open var maximumValue: Float = 1 { didSet { value = number } }
    open var isContinuous = true
    open var minimumTrackTintColor: UIColor? { didSet { changed() } }
    open var maximumTrackTintColor: UIColor?
    open var thumbTintColor: UIColor?
    open func setValue(_ value: Float, animated: Bool) { self.value = value }

    override var isElement: Bool { true }
    @_spi(Resources) open override var hasOwnSize: (width: Bool, height: Bool) { (false, true) }
    @_spi(Resources) open override var content: Group? {
        let shown = Binding<Float> { [unowned self] in number } set: { [unowned self] in
            value = $0
            sendActions(for: .valueChanged)
        }
        let top = maximumValue > minimumValue ? maximumValue : minimumValue + 1
        return Group(any: Slider(value: shown, in: minimumValue...top).tint(Color(minimumTrackTintColor ?? tintColor)).disabled(!isEnabled))
    }
}
