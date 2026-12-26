import Foundation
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

private struct Frame: Encodable {
    let step: Int
    let tree: [Node]
}

private struct Trace: Encodable {
    var frames: [Frame] = []
    var completed = 0
    var failure: String?
}

@_cdecl("swift_host_load_codecs")
func loadCodecs() {
    _ = try? JSONDecoder().decode([[String]].self, from: Data("[[\"\"]]".utf8))
    _ = try? JSONEncoder().encode(Trace(frames: [Frame(step: 0, tree: [Node(kind: "")])]))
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
    static var unsupported: String?

    static func run(_ root: any View) throws {
        let steps = try JSONDecoder().decode([[String]].self, from: FileHandle.standardInput.readDataToEndOfFile())
        var trace = Trace()
        var tree = root.nodes
        trace.frames.append(Frame(step: 0, tree: tree))
        for step in steps {
            if unsupported != nil { break }
            let op = step[0]
            let target = step[1]
            let leaves = tree.flatMap { $0.leaves() }
            if op == "expect" || op == "absent" {
                let visible = leaves.compactMap { $0.kind == "field" && $0.value != "" ? $0.value : $0.title }
                if visible.contains(target) != (op == "expect") {
                    trace.failure = "\(op) \(target.debugDescription); visible: \(visible)"
                    break
                }
            } else {
                let matches = leaves.filter {
                    ($0.tap != nil || $0.enter != nil) && ($0.identifier == target || $0.title == target)
                }
                guard matches.count == 1, let control = matches.first else {
                    trace.failure = "Expected one control named \(target.debugDescription), found \(matches.count)"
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
                    } else if op == "enter", let enter = control.enter {
                        enter(step[2])
                    } else {
                        trace.failure = "\(target) does not support \(op)"
                        break
                    }
                    tree = root.nodes
                    trace.frames.append(Frame(step: trace.completed + 1, tree: tree))
                    if unsupported != nil { break }
                }
            }
            trace.completed += 1
        }
        if let unsupported { trace.failure = unsupported }
        let fd = open("trace.json", O_WRONLY | O_CREAT | O_TRUNC, 0o666)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: JSONEncoder().encode(trace))
        try file.close()
    }
}
