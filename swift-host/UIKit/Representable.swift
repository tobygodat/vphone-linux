@_spi(Resources) import SwiftUI

@preconcurrency @MainActor public struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
    public let coordinator: Representable.Coordinator
    public fileprivate(set) var transaction = Transaction()
    public fileprivate(set) var environment: EnvironmentValues
}

@preconcurrency @MainActor public struct UIViewControllerRepresentableContext<Representable: UIViewControllerRepresentable> {
    public let coordinator: Representable.Coordinator
    public fileprivate(set) var transaction = Transaction()
    public fileprivate(set) var environment: EnvironmentValues
}

@preconcurrency @MainActor public protocol UIViewRepresentable: View where Body == Group {
    associatedtype UIViewType: UIView
    associatedtype Coordinator = Void
    typealias Context = UIViewRepresentableContext<Self>

    func makeUIView(context: Context) -> UIViewType
    func updateUIView(_ uiView: UIViewType, context: Context)
    static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator)
    func makeCoordinator() -> Coordinator
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize?
}

extension UIViewRepresentable {
    public static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize? { nil }
    public var body: Group { Group(any: HostedView(self) { HostedUIView(self, $0) }) }
}

extension UIViewRepresentable where Coordinator == Void {
    public func makeCoordinator() {}
}

@preconcurrency @MainActor public protocol UIViewControllerRepresentable: View where Body == Group {
    associatedtype UIViewControllerType: UIViewController
    associatedtype Coordinator = Void
    typealias Context = UIViewControllerRepresentableContext<Self>

    func makeUIViewController(context: Context) -> UIViewControllerType
    func updateUIViewController(_ uiViewController: UIViewControllerType, context: Context)
    static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator)
    func makeCoordinator() -> Coordinator
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize?
}

extension UIViewControllerRepresentable {
    public static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize? { nil }
    public var body: Group { Group(any: HostedView(self) { HostedUIViewController(self, $0) }) }
}

extension UIViewControllerRepresentable where Coordinator == Void {
    public func makeCoordinator() {}
}

/// The size an app gives for its view. The host can't tell what the view is offered, so it offers the screen's width.
@MainActor private func fitted(_ view: UIView, _ type: Any.Type, _ size: (ProposedViewSize) -> CGSize?) -> Group {
    let screen = ProposedViewSize(width: UIScreen.main.bounds.width, height: nil)
    guard let size = size(screen) else { return view.hosted }
    SideEffects.reached("\(type).sizeThatFits", "it was offered the width of the screen")
    return Group(any: view.hosted.frame(width: Double(size.width), height: Double(size.height)))
}

private final class HostedUIView<Representable: UIViewRepresentable>: Hosted {
    private var representable: Representable
    private var context: Representable.Context
    private let view: Representable.UIViewType

    init(_ representable: Representable, _ environment: EnvironmentValues) {
        self.representable = representable
        context = Representable.Context(coordinator: representable.makeCoordinator(), environment: environment)
        view = representable.makeUIView(context: context)
        super.init()
        view.host = self
    }

    override func update(_ representable: Any, _ environment: EnvironmentValues) {
        self.representable = representable as! Representable
        context.environment = environment
        self.representable.updateUIView(view, context: context)
        changed()
    }

    override var content: Group {
        fitted(view, Representable.self) { representable.sizeThatFits($0, uiView: view, context: context) }
    }

    override func appear() { view.enterWindow(true) }

    /// Apple updates a view once more before it takes it away.
    override func disappear() {
        representable.updateUIView(view, context: context)
        Representable.dismantleUIView(view, coordinator: context.coordinator)
        view.enterWindow(false)
        view.host = nil
    }
}

private final class HostedUIViewController<Representable: UIViewControllerRepresentable>: Hosted {
    private var representable: Representable
    private var context: Representable.Context
    private let controller: Representable.UIViewControllerType

    init(_ representable: Representable, _ environment: EnvironmentValues) {
        self.representable = representable
        context = Representable.Context(coordinator: representable.makeCoordinator(), environment: environment)
        controller = representable.makeUIViewController(context: context)
        super.init()
        controller.close = { environment.dismiss() }
        controller.view.host = self
    }

    override func update(_ representable: Any, _ environment: EnvironmentValues) {
        self.representable = representable as! Representable
        context.environment = environment
        controller.close = { environment.dismiss() }
        self.representable.updateUIViewController(controller, context: context)
        changed()
    }

    override var content: Group {
        fitted(controller.view, Representable.self) { representable.sizeThatFits($0, uiViewController: controller, context: context) }
    }

    override func appear() {
        controller.view.enterWindow(true)
        controller.show(true)
    }

    override func disappear() {
        representable.updateUIViewController(controller, context: context)
        Representable.dismantleUIViewController(controller, coordinator: context.coordinator)
        controller.show(false)
        controller.view.enterWindow(false)
        controller.view.host = nil
    }
}
