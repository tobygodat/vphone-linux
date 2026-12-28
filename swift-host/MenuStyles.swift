/// A menu's label looks the same in every style. `.button` leaves the look to `buttonStyle`, as on iOS.
@MainActor public protocol MenuStyle {}
public struct DefaultMenuStyle: MenuStyle { public init() {} }
public struct ButtonMenuStyle: MenuStyle { public init() {} }
public struct BorderlessButtonMenuStyle: MenuStyle { public init() {} }
extension MenuStyle where Self == DefaultMenuStyle { public static var automatic: Self { Self() } }
extension MenuStyle where Self == ButtonMenuStyle { public static var button: Self { Self() } }
extension MenuStyle where Self == BorderlessButtonMenuStyle { public static var borderlessButton: Self { Self() } }
extension View {
    public func menuStyle(_ style: some MenuStyle) -> some View { self }
    /// The arrow beside a menu shows on a Mac only.
    public func menuIndicator(_ visibility: Visibility) -> some View { self }
}
