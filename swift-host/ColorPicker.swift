/// Shows the color. A check sets it with `pick`, since the panel of colors does not open.
public struct ColorPicker: View, Primitive {
    public let body: Group

    public init(selection: Binding<Color>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Group) {
        let label = label()
        body = Group { tree in
            let label = tree.render(label, at: .position(0)), name = Node.title(of: [label]), now = selection.wrappedValue
            let control = tree.adjustable(.color, name, value: now.rawValue) { step, text in
                guard step == "pick" else { return "Use pick on a color picker." }
                let digits = text.dropFirst()
                guard text.first == "#", [6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit) else {
                    return "pick takes a color such as #ff8000, or #ff800080 with its opacity, not \(text.debugDescription)"
                }
                selection.wrappedValue = Color(hex: "#" + (supportsOpacity ? digits : digits.prefix(6)).lowercased())
                return nil
            }
            let rainbow = AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)
            let well = ZStack {
                Circle().strokeBorder(rainbow, lineWidth: 3)
                Circle().fill(now).padding(5)
            }.frame(width: 28, height: 28)
            return tree.render(Labeled.body(label, well.group, isHidden: tree.environment.hidesLabels).modify { $0.adjust = control })
        }
    }
    @_disfavoredOverload public init(_ title: some StringProtocol, selection: Binding<Color>, supportsOpacity: Bool = true) {
        self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(String(title)) }
    }
}
