@_spi(Resources) import SwiftUI
import UniformTypeIdentifiers

public enum DropOperation: Hashable, Sendable { case cancel, forbidden, copy, move, delete }
public struct DropProposal: Sendable {
    public let operation: DropOperation
    public init(operation: DropOperation) { self.operation = operation }
}

@MainActor @preconcurrency public struct DropInfo {
    fileprivate let provider: NSItemProvider
    /// The middle of the view, in its own coordinates.
    public let location: CGPoint

    public func hasItemsConforming(to types: [UTType]) -> Bool { hasItemsConforming(to: types.map(\.identifier)) }
    public func hasItemsConforming(to types: [String]) -> Bool { types.contains(where: provider.hasItemConformingToTypeIdentifier) }
    public func itemProviders(for types: [UTType]) -> [NSItemProvider] { hasItemsConforming(to: types) ? [provider] : [] }
    public func itemProviders(for types: [String]) -> [NSItemProvider] { hasItemsConforming(to: types) ? [provider] : [] }
}

@MainActor @preconcurrency public protocol DropDelegate {
    func validateDrop(info: DropInfo) -> Bool
    func performDrop(info: DropInfo) -> Bool
    func dropEntered(info: DropInfo)
    func dropUpdated(info: DropInfo) -> DropProposal?
    func dropExited(info: DropInfo)
}
extension DropDelegate {
    public func validateDrop(info: DropInfo) -> Bool { true }
    public func dropEntered(info: DropInfo) {}
    public func dropUpdated(info: DropInfo) -> DropProposal? { nil }
    public func dropExited(info: DropInfo) {}
}

extension View {
    public func onDrag(_ data: @escaping () -> NSItemProvider) -> some View { dragged(data) }
    /// The preview shows only while a finger drags it.
    public func onDrag(_ data: @escaping () -> NSItemProvider, @ViewBuilder preview: () -> Group) -> some View { dragged(data) }

    public func onDrop(of types: [String], delegate: some DropDelegate) -> some View {
        func info(_ load: Any, _ place: CGPoint = .zero) -> DropInfo {
            DropInfo(provider: load as? NSItemProvider ?? NSItemProvider(value: load), location: place)
        }
        return dropping(DropTarget(
            takes: { info($0).hasItemsConforming(to: types) && delegate.validateDrop(info: info($0)) },
            entered: { delegate.dropEntered(info: info($0, $1)) },
            updated: {
                switch delegate.dropUpdated(info: info($0, $1))?.operation {
                case .cancel, .forbidden: false
                default: true
                }
            },
            dropped: { delegate.performDrop(info: info($0, $1)) },
            exited: { delegate.dropExited(info: info($0, $1)) }
        ))
    }
    public func onDrop(of types: [UTType], delegate: some DropDelegate) -> some View { onDrop(of: types.map(\.identifier), delegate: delegate) }

    public func onDrop(of types: [String], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider], CGPoint) -> Bool) -> some View {
        onDrop(of: types, delegate: ActionDelegate(types: types, isTargeted: isTargeted, action: action))
    }
    public func onDrop(of types: [String], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider]) -> Bool) -> some View {
        onDrop(of: types, isTargeted: isTargeted) { providers, _ in action(providers) }
    }
    public func onDrop(of types: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider], CGPoint) -> Bool) -> some View {
        onDrop(of: types.map(\.identifier), isTargeted: isTargeted, perform: action)
    }
    public func onDrop(of types: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping ([NSItemProvider]) -> Bool) -> some View {
        onDrop(of: types.map(\.identifier), isTargeted: isTargeted) { providers, _ in action(providers) }
    }
}

private struct ActionDelegate: DropDelegate {
    let types: [String], isTargeted: Binding<Bool>?, action: ([NSItemProvider], CGPoint) -> Bool
    func dropEntered(info: DropInfo) { isTargeted?.wrappedValue = true }
    func dropExited(info: DropInfo) { isTargeted?.wrappedValue = false }
    func performDrop(info: DropInfo) -> Bool {
        isTargeted?.wrappedValue = false
        return action(info.itemProviders(for: types), info.location)
    }
}
