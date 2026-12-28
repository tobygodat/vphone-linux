import FoundationEssentials

/// Controls whose value a check sets directly: `["slide", name, "0.5"]`, `["adjust", name, "up"]` and `["pick", name, value]`.
/// Only apps with such a control link this file.
@MainActor final class Adjustable: Note {
    enum Kind: String { case slider = "Slider", stepper = "Stepper", date = "DatePicker", color = "ColorPicker" }
    let kind: Kind
    let name: String?
    let value: String?
    /// Runs one step with its last word. Returns why it can't.
    let change: (_ step: String, _ value: String) -> String?

    init(_ kind: Kind, _ name: String?, value: String?, change: @escaping (String, String) -> String?) {
        (self.kind, self.name, self.value, self.change) = (kind, name, value, change)
    }
}

@MainActor private final class Adjuster: Adjusting {
    static let shared = Adjuster()

    /// The controls on screen by every name a check can use. One without a name goes by its type, and its number if there are more.
    private func find(_ target: String, in tree: [Node]) -> [(control: Adjustable, isEnabled: Bool)] {
        var found: [(control: Adjustable, isEnabled: Bool, names: [String])] = []
        func look(_ nodes: [Node], _ isEnabled: Bool) {
            for node in nodes where !node.isHidden {
                let isEnabled = isEnabled && node.disabled != true
                if let control = node.adjust as? Adjustable {
                    let names = [node.identifier, node.label, control.name].compactMap { $0 }.filter { !$0.isEmpty }
                    found.append((control, isEnabled, names))
                }
                look(node.children ?? [], isEnabled)
                for case .behind(let nodes, _) in node.steps { look(nodes, isEnabled) }
                for case .front(let nodes, _) in node.steps { look(nodes, isEnabled) }
            }
        }
        look(tree, true)
        let named = found.filter { $0.names.contains(target) }
        if !named.isEmpty { return named.map { ($0.control, $0.isEnabled) } }
        for kind in [Adjustable.Kind.slider, .stepper, .date, .color] {
            let same = found.filter { $0.names.isEmpty && $0.control.kind == kind }
            if target == kind.rawValue { return same.map { ($0.control, $0.isEnabled) } }
            for (index, item) in same.enumerated() where target == "\(kind.rawValue) \(index + 1)" { return [(item.control, item.isEnabled)] }
        }
        return []
    }

    func perform(_ step: [String], in tree: [Node]) -> String? {
        let found = find(step[1], in: tree)
        guard found.count == 1, let (control, isEnabled) = found.first else {
            return "Expected one slider, stepper or picker named \(step[1].debugDescription), found \(found.count)"
        }
        guard isEnabled else { return "\(step[1]) is disabled" }
        return control.change(step[0], step[2])
    }

    func value(of target: String, in tree: [Node]) -> String?? {
        let found = find(target, in: tree)
        return found.count == 1 ? .some(found[0].control.value) : nil
    }
}

extension ViewTree {
    func adjustable(_ kind: Adjustable.Kind, _ name: String?, value: String?, change: @escaping (String, String) -> String?) -> Adjustable {
        adjusting = Adjuster.shared
        return Adjustable(kind, name, value: value, change: change)
    }
}

/// A number as VoiceOver reads it, with up to three decimals.
func spoken(_ value: Double) -> String {
    let rounded = (value * 1000).rounded() / 1000
    if let whole = Int(exactly: rounded) { return String(whole) }
    return rounded.description
}

func spoken(_ value: some Any) -> String {
    switch value {
    case let value as Double: spoken(value)
    case let value as Float: spoken(Double(value))
    case let value as CGFloat: spoken(Double(value))
    default: "\(value)"
    }
}

/// A control with its label at the leading edge.
@MainActor enum Labeled {
    static func body(_ label: [Node], _ control: Group, isHidden: Bool) -> Group {
        if isHidden || label.isEmpty { return control }
        return HStack(spacing: 8) {
            Group(label).frame(maxWidth: .infinity, alignment: .leading)
            control
        }.body
    }
}

extension View {
    /// Leaves out the labels of toggles, steppers and pickers. Checks still find the control by its label.
    public func labelsHidden() -> some View { environment(\.hidesLabels, true) }
}
