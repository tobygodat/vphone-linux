import FoundationEssentials
import Glibc

@MainActor public protocol App {
    associatedtype Body: Scene
    init()
    var body: Body { get }
}

extension App {
    public static func main() throws {
        try Self().body.run()
    }
}

@MainActor public protocol Scene {
    func run() throws
}

public struct WindowGroup: Scene {
    private let root: any View
    public init<Root: View>(content: () -> Root) {
        Host.buildingRoot = true
        root = content()
        Host.buildingRoot = false
        if root is Primitive {
            Host.unsupported = "WindowGroup needs a custom root View, not an eagerly built control or stack"
        }
    }
    public func run() throws { try Host.run(root) }
}

private struct Frame {
    let step: Int
    let tree: [Node]
}

private struct Trace {
    var frames: [Frame] = []
    var completed = 0
    var failure: String?

    func encoded() throws -> String {
        var json = "{\"completed\":\(completed),\"frames\":["
        for (index, frame) in frames.enumerated() {
            if index != 0 { json += "," }
            json += "{\"step\":\(frame.step),\"tree\":"
            try json.appendNodes(frame.tree)
            json += "}"
        }
        json += "]"
        if let failure { json += ",\"failure\":" + (try quoted(failure)) }
        json += "}"
        return json
    }
}

private func quoted(_ text: String) throws -> String {
    if text.utf8.allSatisfy({ $0 >= 32 && $0 != 34 && $0 != 92 }) {
        return "\"\(text)\""
    }
    return String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
}

private extension String {
    mutating func appendNumber(_ key: String, _ value: Double) throws {
        self += ",\"\(key)\":"
        if let integer = Int(exactly: value) {
            self += String(integer)
        } else {
            self += String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
        }
    }

    mutating func appendNodes(_ nodes: [Node]) throws {
        self += "["
        for (index, node) in nodes.enumerated() {
            if index != 0 { self += "," }
            self += "{\"kind\":\"\(node.kind)\""
            if let title = node.title { self += ",\"title\":" + (try quoted(title)) }
            if let value = node.value { self += ",\"value\":" + (try quoted(value)) }
            if let id = node.identifier { self += ",\"identifier\":" + (try quoted(id)) }
            if let children = node.children {
                self += ",\"children\":"
                try appendNodes(children)
            }
            if let gap = node.gap { try appendNumber("gap", gap) }
            if let padding = node.padding { try appendNumber("padding", padding) }
            if let radius = node.radius { try appendNumber("radius", radius) }
            if let disabled = node.disabled { self += ",\"disabled\":\(disabled)" }
            if let bold = node.bold { self += ",\"bold\":\(bold)" }
            if let alignment = node.alignment { self += ",\"alignment\":\"\(alignment.rawValue)\"" }
            if let font = node.font { self += ",\"font\":\"\(font.rawValue)\"" }
            if let foreground = node.foreground { self += ",\"foreground\":\"\(foreground.rawValue)\"" }
            if let background = node.background { self += ",\"background\":\"\(background.rawValue)\"" }
            if let style = node.style { self += ",\"style\":\"\(style.rawValue)\"" }
            if let tint = node.tint { self += ",\"tint\":\"\(tint.rawValue)\"" }
            if let title = node.navigationTitle { self += ",\"navigationTitle\":" + (try quoted(title)) }
            if let keyboard = node.keyboardType { self += ",\"keyboardType\":\"\(keyboard.rawValue)\"" }
            if let padding = node.edgePadding {
                self += ",\"edgePadding\":"
                self += String(decoding: try JSONEncoder().encode(padding), as: UTF8.self)
            }
            self += "}"
        }
        self += "]"
    }
}

@_cdecl("swift_host_load_codecs")
func loadCodecs() {
    _ = try? JSONDecoder().decode([[String]].self, from: Data("[[\"\"]]".utf8))
}

extension Node {
    fileprivate func leaves(disabled parent: Bool = false) -> [Node] {
        let disabled = parent || self.disabled == true
        if let children { return children.flatMap { $0.leaves(disabled: disabled) } }
        var leaf = self
        leaf.disabled = disabled
        return [leaf]
    }
}

@MainActor enum Host {
    static var buildingRoot = false
    static var buildingBody = false
    static var unsupported: String?

    static func run(_ root: any View) throws {
        var input = ""
        while let line = readLine(strippingNewline: false) { input += line }
        let steps = try JSONDecoder().decode([[String]].self, from: Data(input.utf8))
        var trace = Trace()
        let views = ViewTree()
        var tree = views.render(root)
        trace.frames.append(Frame(step: 0, tree: tree))
        for step in steps {
            if unsupported != nil { break }
            let op = step[0]
            let target = step[1]
            let leaves = tree.flatMap { $0.leaves() }
            if op == "expect" || op == "absent" {
                let visible = leaves.lazy.compactMap { $0.kind == "field" && $0.value != "" ? $0.value : $0.title }
                if visible.contains(target) != (op == "expect") {
                    trace.failure = "\(op) \(target.debugDescription); visible: \(Array(visible))"
                    break
                }
            } else {
                let enabledOnly = op == "enterEnabled"
                let matches = leaves.filter {
                    ($0.tap != nil || $0.enter != nil) && ($0.identifier == target || $0.title == target)
                        && (!enabledOnly || $0.disabled != true)
                }
                guard matches.count == 1, let control = matches.first else {
                    let kind = enabledOnly ? "enabled control" : "control"
                    trace.failure = "Expected one \(kind) named \(target.debugDescription), found \(matches.count)"
                    break
                }
                if op == "value" {
                    guard let value = control.value, value == step[2] else {
                        trace.failure = "Expected \(step[2].debugDescription), got \(control.value?.debugDescription ?? "no value")"
                        break
                    }
                } else {
                    guard control.disabled != true else {
                        trace.failure = "\(target) is disabled"
                        break
                    }
                    if op == "tap", let tap = control.tap {
                        tap()
                    } else if op == "enter" || enabledOnly, let enter = control.enter {
                        enter(step[2])
                    } else {
                        trace.failure = "\(target) does not support \(op)"
                        break
                    }
                    tree = views.render(root)
                    trace.frames.append(Frame(step: trace.completed + 1, tree: tree))
                    if unsupported != nil { break }
                }
            }
            trace.completed += 1
        }
        if let unsupported { trace.failure = unsupported }
        let json = try trace.encoded()
        guard let file = fopen("trace.json", "w") else { throw POSIXError(.EIO) }
        let written = fputs(json, file)
        guard fclose(file) == 0, written >= 0 else { throw POSIXError(.EIO) }
    }
}
