/// What `ShareLink` can share: text, web addresses and pictures.
public protocol Transferable: Sendable {
    associatedtype Representation = Never
    @TransferRepresentationBuilder<Self> static var transferRepresentation: Representation { get }
}
extension Transferable where Representation == Never {
    public static var transferRepresentation: Never { fatalError("Transferable: this type has no transferRepresentation") }
}
/// Tells each part of a `transferRepresentation` which type it is for. The parts are in the module UniformTypeIdentifiers.
@resultBuilder public enum TransferRepresentationBuilder<Item: Transferable> {
    public static func buildBlock() -> Never { fatalError("Transferable: an empty transferRepresentation") }
}
extension String: Transferable {}
extension URL: Transferable {}
extension Image: @unchecked Transferable {}

/// Only the share sheet shows it, and checks don't see that sheet.
@preconcurrency @MainActor public struct SharePreview {
    public init(_ title: Text) {}
    public init(_ title: Text, image: Image) {}
    public init(_ title: Text, icon: Image) {}
    public init(_ title: Text, image: Image, icon: Image) {}
    @_disfavoredOverload public init(_ title: some StringProtocol) {}
    @_disfavoredOverload public init(_ title: some StringProtocol, image: Image) {}
    @_disfavoredOverload public init(_ title: some StringProtocol, icon: Image) {}
    @_disfavoredOverload public init(_ title: some StringProtocol, image: Image, icon: Image) {}
}

/// A button for the share sheet. A tap leaves the screen as it is, and a check sees it with `["did", "share", "https://example.com"]`.
public struct ShareLink: View, Primitive {
    public let body: Group

    private init(sharing items: [any Transferable], label: Group) {
        body = Button {
            SideEffects.record("share", items.map { ($0 as? URL)?.absoluteString ?? ($0 as? String) ?? "\(type(of: $0))" }.joined(separator: ", "))
        } label: { label }.body
    }
    @MainActor private static func standard(_ title: Text) -> Group {
        Label { title } icon: { Image(systemName: "square.and.arrow.up") }.body
    }

    public init(item: some Transferable, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Group) {
        self.init(sharing: [item], label: label())
    }
    public init(item: some Transferable, subject: Text? = nil, message: Text? = nil, preview: SharePreview, @ViewBuilder label: () -> Group) {
        self.init(sharing: [item], label: label())
    }
    public init(item: some Transferable, subject: Text? = nil, message: Text? = nil, preview: SharePreview? = nil) {
        self.init(Text(verbatim: "Share…"), item: item)
    }
    public init(_ title: Text, item: some Transferable, subject: Text? = nil, message: Text? = nil, preview: SharePreview? = nil) {
        self.init(sharing: [item], label: Self.standard(title))
    }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, item: some Transferable, subject: Text? = nil, message: Text? = nil, preview: SharePreview? = nil
    ) {
        self.init(Text(String(title)), item: item)
    }

    public init<Items: Collection>(items: Items, subject: Text? = nil, message: Text? = nil, @ViewBuilder label: () -> Group) where Items.Element: Transferable {
        self.init(sharing: Array(items), label: label())
    }
    public init<Items: Collection>(
        items: Items, subject: Text? = nil, message: Text? = nil, preview: (Items.Element) -> SharePreview, @ViewBuilder label: () -> Group
    ) where Items.Element: Transferable {
        self.init(sharing: Array(items), label: label())
    }
    public init<Items: Collection>(items: Items, subject: Text? = nil, message: Text? = nil) where Items.Element: Transferable {
        self.init(sharing: Array(items), label: Self.standard(Text(verbatim: "Share…")))
    }
    public init<Items: Collection>(
        items: Items, subject: Text? = nil, message: Text? = nil, preview: (Items.Element) -> SharePreview
    ) where Items.Element: Transferable {
        self.init(items: items)
    }
}

/// iOS decides by itself whether to show the request, so nothing changes on the screen. A check sees it with `["did", "review", "request"]`.
@preconcurrency @MainActor public struct RequestReviewAction: Sendable {
    nonisolated init() {}
    public func callAsFunction() { SideEffects.record("review", "request") }
}

extension EnvironmentValues {
    public var requestReview: RequestReviewAction { RequestReviewAction() }
}
