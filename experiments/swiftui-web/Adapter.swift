import Foundation
import SwiftUI
import SwiftUIWebCore
import WebGraphics
import WebGraphicsCairo

private struct Leaf {
    var kind: String
    var title: String
    var value: String?
    var identifier: String?
    var disabled = false
    var frame = CGRect.zero
    var act: ((String?) -> Void)?

    var visible: String { kind == "field" && value?.isEmpty == false ? value! : title }

    var json: [String: Any] {
        var fields: [String: Any] = ["kind": kind, "title": title]
        if let value { fields["value"] = value }
        if let identifier { fields["identifier"] = identifier }
        if kind != "text" { fields["disabled"] = disabled }
        fields["rect"] = [frame.minX, frame.minY, frame.width, frame.height].map {
            $0.isFinite ? (Double($0) * 100).rounded() / 100 : -1
        }
        return fields
    }
}

@MainActor private final class Screen {
    let runtime: Runtime
    let size = CGSize(width: 390, height: 844)
    var clock = 0.0

    init(_ runtime: Runtime) {
        self.runtime = runtime
        runtime.hostPlatformProfile = .iOS
        settle()
    }

    func settle() {
        for _ in 0..<200 {
            let animating = runtime.advanceFrame(elapsed: 0.05)
            runtime.layout(in: size)
            if !animating && !runtime.needsFrame { break }
        }
    }

    func press(_ frame: CGRect) {
        let point = CGPoint(x: frame.midX, y: frame.midY)
        clock += 1
        runtime.pointerDown(at: point, type: .touch, time: clock)
        runtime.pointerUp(at: point, time: clock + 0.05)
    }

    func painted() -> [Leaf] {
        var transform = CGAffineTransform.identity
        var saved: [CGAffineTransform] = []
        var leaves: [Leaf] = []
        for command in runtime.render(scale: 2).commands {
            switch command {
            case .save: saved.append(transform)
            case .restore: transform = saved.popLast() ?? .identity
            case .concat(let next): transform = next.concatenating(transform)
            case .drawText(let text, _, let origin, _):
                leaves.append(Leaf(kind: "text", title: text, frame: CGRect(origin: origin.applying(transform), size: .zero)))
            default: break
            }
        }
        return leaves
    }

    func leaves() -> [Leaf] {
        let semantics = runtime.semanticsTree()
        let known = semantics.map { $0.label + "\n" + ($0.textInput?.text ?? "") }
        let extra = painted().filter { text in !known.contains { $0.contains(text.title) } }
        return extra + semantics.map { node in
            let id = node.identifier, runtime = runtime
            var leaf = Leaf(
                kind: "text", title: node.label, identifier: node.accessibilityIdentifier,
                disabled: !node.isEnabled, frame: node.frame
            )
            switch node.role {
            case .button, .link:
                leaf.kind = "button"
                leaf.act = { _ in runtime.activate(semanticsIdentifier: id) }
            case .checkbox, .switch:
                leaf.kind = "toggle"
                leaf.value = node.isOn == true ? "on" : "off"
                leaf.act = { _ in runtime.activate(semanticsIdentifier: id) }
            case .textField:
                leaf.kind = "field"
                leaf.value = node.textInput?.text ?? ""
                leaf.act = { text in
                    runtime.textField(id, focused: true)
                    runtime.textField(id, didChange: text ?? "")
                    runtime.textField(id, focused: false)
                }
            default:
                leaf.act = { [self] _ in press(node.frame) }
            }
            return leaf
        }
    }

    /// Returns why the step failed, or nil.
    func apply(_ step: [String], to leaves: [Leaf]) -> String? {
        let op = step[0], target = step[1]
        if op == "expect" || op == "absent" {
            let visible = leaves.map(\.visible)
            return visible.contains(target) == (op == "expect") ? nil : "\(op) \(target); visible: \(visible)"
        }
        guard ["tap", "enter", "value"].contains(op) else { return "Unsupported step: \(op)" }
        guard op == "tap" || step.count == 3 else { return "\(op) needs a value" }
        var found = leaves.filter { $0.kind != "text" && ($0.title == target || $0.identifier == target) }
        if found.isEmpty && op == "tap" { found = leaves.filter { $0.title == target && $0.act != nil } }
        guard found.count == 1, let control = found.first else { return "Found \(found.count) controls named \(target)" }
        if op == "value" {
            return control.value == step[2] ? nil : "Expected \(step[2]), got \(control.value ?? "no value")"
        }
        if control.disabled { return "\(target) is disabled" }
        if op == "enter" && control.kind != "field" { return "\(target) does not accept text" }
        control.act?(op == "enter" ? step[2] : nil)
        settle()
        return nil
    }
}

@MainActor private func drive(_ runtime: Runtime) {
    let environment = ProcessInfo.processInfo.environment
    do {
        let steps = try JSONDecoder().decode([[String]].self, from: FileHandle.standardInput.readDataToEndOfFile())
        guard steps.allSatisfy({ $0.count >= 2 }) else { throw CocoaError(.coderInvalidValue) }
        let screen = Screen(runtime)
        var leaves = screen.leaves(), completed = 0, failure: String?
        var frames: [[String: Any]] = [["step": 0, "tree": leaves.map(\.json)]]
        for step in steps {
            failure = screen.apply(step, to: leaves)
            if failure != nil { break }
            completed += 1
            if step[0] == "tap" || step[0] == "enter" {
                leaves = screen.leaves()
                frames.append(["step": completed, "tree": leaves.map(\.json)])
            }
        }
        var trace: [String: Any] = ["completed": completed, "frames": frames]
        if let failure { trace["failure"] = failure }
        let data = try JSONSerialization.data(withJSONObject: trace, options: [.sortedKeys, .withoutEscapingSlashes])
        if let path = environment["VPHONE_TRACE"] { try data.write(to: URL(fileURLWithPath: path)) }
        if let path = environment["VPHONE_PNG"] {
            let white = RGBA(r: 255, g: 255, b: 255, a: 1)
            let image = CairoPainter().image(of: runtime.render(scale: 2), size: screen.size, scale: 2, background: white)
            CairoPainter.writePNG(image.surface, to: path)
        }
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(2)
    }
}

@MainActor private func cairoText() -> any TextEngine { CairoTextEngine() }

@_cdecl("vphone_install") func vphoneInstall() {
    MainActor.assumeIsolated {
        _vphoneHook = drive
        _vphoneTextEngine = cairoText
    }
}
