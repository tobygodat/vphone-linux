import Foundation
@_spi(Resources) import SwiftUI

/// The state of a task that loads the customer's entitlements.
public enum EntitlementTaskState<State> {
    case loading
    case failure(any Error)
    case success(State)

    /// The loaded value, or nil while loading or after a failure.
    public var value: State? {
        if case .success(let value) = self { return value }
        return nil
    }

    /// The state with its loaded value transformed; a thrown error becomes a failure.
    public func map<T>(_ transform: (State) async throws -> T) async -> EntitlementTaskState<T> {
        switch self {
        case .loading: return .loading
        case .failure(let error): return .failure(error)
        case .success(let value):
            do { return .success(try await transform(value)) } catch { return .failure(error) }
        }
    }
}

extension EntitlementTaskState: Sendable where State: Sendable {}

/// What a product view shows, for a style of the app's own.
@MainActor public struct ProductViewStyleConfiguration {
    public struct Icon: View {
        let content: Group
        public var body: some View { content }
    }
    public let productID: Product.ID
    public let product: Product?
    public let state: Product.TaskState
    public let hasCurrentEntitlement = false
    public let icon: Icon
    public internal(set) var descriptionVisibility = Visibility.automatic

    /// Nothing can be bought.
    public func purchase() { reached("ProductView", "nothing can be bought") }
    public func purchase(options: Set<Product.PurchaseOption>) { purchase() }
}

@MainActor @preconcurrency public protocol ProductViewStyle {
    associatedtype Body: View
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
    typealias Configuration = ProductViewStyleConfiguration
}
private struct ProductViewStyleKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: (any ProductViewStyle)? = nil
}
private struct ProductDescriptionVisibilityKey: EnvironmentKey { static let defaultValue = Visibility.automatic }
extension EnvironmentValues {
    fileprivate var productStyle: (any ProductViewStyle)? {
        get { self[ProductViewStyleKey.self] }
        set { self[ProductViewStyleKey.self] = newValue }
    }
    fileprivate var productDescription: Visibility {
        get { self[ProductDescriptionVisibilityKey.self] }
        set { self[ProductDescriptionVisibilityKey.self] = newValue }
    }
}

/// The icon beside or above the product's name, description and price. Apple's exact layout isn't recorded.
private struct StandardProduct: View {
    enum Size { case compact, regular, large }
    let configuration: ProductViewStyleConfiguration
    let size: Size

    var body: some View {
        if size == .large {
            VStack(spacing: 8) { configuration.icon; details }
        } else {
            HStack(spacing: size == .compact ? 8 : 12) { configuration.icon; details; Spacer(minLength: 0) }
        }
    }
    private var described: Bool {
        configuration.descriptionVisibility == .visible || configuration.descriptionVisibility == .automatic && size != .compact
    }
    @ViewBuilder private var details: some View {
        if let product = configuration.product {
            VStack(alignment: .leading, spacing: 2) {
                Text(product.displayName).font(.headline)
                if described, !product.description.isEmpty { Text(product.description).font(.subheadline).foregroundStyle(.secondary) }
                Text(product.displayPrice).font(.subheadline)
            }
        } else {
            Text("Unavailable").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

public struct AutomaticProductViewStyle: ProductViewStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { StandardProduct(configuration: configuration, size: .regular) }
}
public struct CompactProductViewStyle: ProductViewStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { StandardProduct(configuration: configuration, size: .compact) }
}
public struct RegularProductViewStyle: ProductViewStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { StandardProduct(configuration: configuration, size: .regular) }
}
public struct LargeProductViewStyle: ProductViewStyle {
    public nonisolated init() {}
    public func makeBody(configuration: Configuration) -> some View { StandardProduct(configuration: configuration, size: .large) }
}
extension ProductViewStyle where Self == AutomaticProductViewStyle { public static var automatic: Self { Self() } }
extension ProductViewStyle where Self == CompactProductViewStyle { public static var compact: Self { Self() } }
extension ProductViewStyle where Self == RegularProductViewStyle { public static var regular: Self { Self() } }
extension ProductViewStyle where Self == LargeProductViewStyle { public static var large: Self { Self() } }

/// A product, in the style around it. By its identifier it is never available.
public struct ProductView<Icon: View, PlaceholderIcon: View>: View {
    @Environment(\.productStyle) private var style
    @Environment(\.productDescription) private var descriptionVisibility
    private let base: ProductViewStyleConfiguration

    private init(_ id: Product.ID, _ product: Product?, _ icon: Group) {
        base = ProductViewStyleConfiguration(productID: id, product: product, state: product.map { .success($0) } ?? .unavailable, icon: .init(content: icon))
    }
    public init(id productID: Product.ID, prefersPromotionalIcon: Bool = false,
                @ViewBuilder icon: () -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        self.init(productID, nil, Group(any: placeholderIcon()))
    }
    public init(id productID: Product.ID, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: () -> Icon) where PlaceholderIcon == EmptyView {
        self.init(productID, nil, Group(any: EmptyView()))
    }
    public init(id productID: Product.ID, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView {
        self.init(productID, nil, Group(any: EmptyView()))
    }
    public init(_ product: Product, prefersPromotionalIcon: Bool = false, @ViewBuilder icon: () -> Icon) where PlaceholderIcon == EmptyView {
        self.init(product.id, product, Group(any: icon()))
    }
    public init(_ product: Product, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView {
        self.init(product.id, product, Group(any: EmptyView()))
    }

    public var body: some View {
        var configuration = base
        configuration.descriptionVisibility = descriptionVisibility
        guard let style else { return Group(any: StandardProduct(configuration: configuration, size: .regular)) }
        func made(_ style: some ProductViewStyle) -> Group { Group(any: style.makeBody(configuration: configuration)) }
        return made(style)
    }
}

/// Products below each other. By their identifiers none is available.
public struct StoreView<Icon: View, PlaceholderIcon: View>: View {
    private struct Item: Identifiable {
        let id: Product.ID, product: Product?
    }
    private let items: [Item]
    private let icon: (Product) -> Group
    private let placeholder: Group

    public init(ids: some Collection<Product.ID>, prefersPromotionalIcon: Bool = false,
                @ViewBuilder icon: @escaping (Product) -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        (items, self.icon, placeholder) = (ids.map { Item(id: $0, product: nil) }, { Group(any: icon($0)) }, Group(any: placeholderIcon()))
    }
    public init(products: some Collection<Product>, prefersPromotionalIcon: Bool = false,
                @ViewBuilder icon: @escaping (Product) -> Icon, @ViewBuilder placeholderIcon: () -> PlaceholderIcon) {
        (items, self.icon, placeholder) = (products.map { Item(id: $0.id, product: $0) }, { Group(any: icon($0)) }, Group(any: placeholderIcon()))
    }
    public init(ids: some Collection<Product.ID>, prefersPromotionalIcon: Bool = false,
                @ViewBuilder icon: @escaping (Product) -> Icon) where PlaceholderIcon == EmptyView {
        (items, self.icon, placeholder) = (ids.map { Item(id: $0, product: nil) }, { Group(any: icon($0)) }, Group(any: EmptyView()))
    }
    public init(ids: some Collection<Product.ID>, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView {
        (items, icon, placeholder) = (ids.map { Item(id: $0, product: nil) }, { _ in Group(any: EmptyView()) }, Group(any: EmptyView()))
    }
    public init(products: some Collection<Product>, prefersPromotionalIcon: Bool = false) where Icon == EmptyView, PlaceholderIcon == EmptyView {
        (items, icon, placeholder) = (products.map { Item(id: $0.id, product: $0) }, { _ in Group(any: EmptyView()) }, Group(any: EmptyView()))
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(items) { item in
                    if let product = item.product { ProductView(product) { icon(product) } } else {
                        ProductView(id: item.id, icon: { placeholder }, placeholderIcon: { placeholder })
                    }
                }
            }
            .padding()
        }
    }
}

/// The app's own text above a note that nothing is available.
public struct SubscriptionStoreView<Content: View>: View {
    private let content: Group

    public init(groupID: String, visibleRelationships: Product.SubscriptionRelationship = .all, @ViewBuilder marketingContent: () -> Content) {
        content = Group(any: marketingContent())
    }
    public init(productIDs: some Collection<Product.ID>, @ViewBuilder marketingContent: () -> Content) { content = Group(any: marketingContent()) }
    public init(subscriptions: some Collection<Product>, @ViewBuilder marketingContent: () -> Content) { content = Group(any: marketingContent()) }
    public init(groupID: String, visibleRelationships: Product.SubscriptionRelationship = .all) where Content == EmptyView { content = Group(any: EmptyView()) }
    public init(productIDs: some Collection<Product.ID>) where Content == EmptyView { content = Group(any: EmptyView()) }
    public init(subscriptions: some Collection<Product>) where Content == EmptyView { content = Group(any: EmptyView()) }

    public var body: some View {
        VStack(spacing: 16) {
            content
            Text("Subscriptions unavailable").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding()
    }
}

extension View {
    public func productViewStyle(_ style: some ProductViewStyle) -> some View { environment(\.productStyle, style) }
    public func productDescription(_ visibility: Visibility) -> some View { environment(\.productDescription, visibility) }
}

/// A kind of button a store view shows.
public struct StoreButtonKind: Hashable, Sendable {
    let name: String
    public static let cancellation = StoreButtonKind(name: "cancellation")
    public static let restorePurchases = StoreButtonKind(name: "restorePurchases")
    public static let redeemCode = StoreButtonKind(name: "redeemCode")
    public static let signIn = StoreButtonKind(name: "signIn")
    public static let policies = StoreButtonKind(name: "policies")
}

/// What the subscribe button of a subscription store shows.
public struct SubscriptionStoreButtonLabel: Hashable, Sendable {
    let name: String
    public static let automatic = SubscriptionStoreButtonLabel(name: "automatic")
    public static let multiline = SubscriptionStoreButtonLabel(name: "multiline")
    public static let singleLine = SubscriptionStoreButtonLabel(name: "singleLine")
    public static let action = SubscriptionStoreButtonLabel(name: "action")
    public static let displayName = SubscriptionStoreButtonLabel(name: "displayName")
    public static let price = SubscriptionStoreButtonLabel(name: "price")
}

extension View {
    /// Shows no sheet, and tells the app that it closed.
    private func closing(_ isPresented: Binding<Bool>, _ call: String, _ closed: @escaping () -> Void = {}) -> some View {
        onChange(of: isPresented.wrappedValue, initial: true) {
            guard isPresented.wrappedValue else { return }
            SideEffects.reached(call, "no App Store sheet opens")
            isPresented.wrappedValue = false
            closed()
        }
    }

    /// Shows or hides a kind of button in the store views inside this view.
    public func storeButton(_ visibility: Visibility, for buttonKinds: StoreButtonKind...) -> some View { self }

    /// Sets the icon of each plan in a subscription store.
    public func subscriptionStoreControlIcon<V: View>(@ViewBuilder icon: @escaping (Product, Product.SubscriptionInfo) -> V) -> some View { self }

    /// Sets what a subscription store's subscribe button shows.
    public func subscriptionStoreButtonLabel(_ label: SubscriptionStoreButtonLabel) -> some View { self }

    /// Sets the background of the plans in a subscription store's picker.
    public func subscriptionStorePickerItemBackground<S: ShapeStyle>(_ style: S) -> some View { self }

    /// Sets the background of the plans in a subscription store's picker, in a shape.
    public func subscriptionStorePickerItemBackground<S: ShapeStyle, T: Shape>(_ style: S, in shape: T) -> some View { self }

    /// Sets the destination of a subscription store's terms or privacy policy button.
    public func subscriptionStorePolicyDestination(url: URL, for policy: SubscriptionStorePolicyKind) -> some View { self }

    /// Runs an action when a purchase starts in a store view inside this view. No purchase starts
    ///.
    public func onInAppPurchaseStart(perform action: (@MainActor (Product) async -> Void)?) -> some View { self }

    /// Runs an action when a purchase ends in a store view inside this view. No purchase starts
    ///.
    public func onInAppPurchaseCompletion(
        perform action: (@MainActor (Product, Result<Product.PurchaseResult, any Error>) async -> Void)?
    ) -> some View { self }

    /// Loads the statuses of a subscription group when the view appears. Here there are
    /// none: the action gets `.success([])`.
    public func subscriptionStatusTask(
        for groupID: String, priority: TaskPriority = .medium,
        action: @escaping @MainActor @Sendable (EntitlementTaskState<[Product.SubscriptionInfo.Status]>) async -> Void
    ) -> some View {
        task(priority: priority) { await action(.success([])) }
    }

    /// Loads the customer's entitlement to a product when the view appears. Here there is
    /// none: the action gets `.success(nil)`.
    public func currentEntitlementTask(
        for productID: String, priority: TaskPriority = .medium,
        action: @escaping @MainActor @Sendable (EntitlementTaskState<VerificationResult<Transaction>?>) async -> Void
    ) -> some View {
        task(priority: priority) { await action(.success(nil)) }
    }

    /// Loads a product when the view appears. No product loads: the action gets
    /// `.unavailable`.
    public func storeProductTask(
        for productID: Product.ID, priority: TaskPriority = .medium,
        action: @escaping @MainActor @Sendable (Product.TaskState) async -> Void
    ) -> some View {
        task(priority: priority) { await action(.unavailable) }
    }

    /// Loads products when the view appears. None loads: the action gets
    /// `.success([], unavailable:)` with every identifier.
    public func storeProductsTask<Identifiers: Collection>(
        for productIDs: Identifiers, priority: TaskPriority = .medium,
        action: @escaping @MainActor @Sendable (Product.CollectionTaskState) async -> Void
    ) -> some View where Identifiers.Element == Product.ID {
        let unavailable = Array(productIDs)
        return task(priority: priority) { await action(.success([], unavailable: unavailable)) }
    }

    /// Chooses the purchase options of store views inside this view. No purchase starts, so they are never asked for.
    public func inAppPurchaseOptions(_ options: ((Product) async -> Set<Product.PurchaseOption>)?) -> some View { self }

    /// Draws a border around product icons in store views inside this view.
    public func productIconBorder() -> some View { self }

    /// Sets the style of a subscription store's terms and privacy policy buttons.
    public func subscriptionStorePolicyForegroundStyle<S: ShapeStyle>(_ style: S) -> some View { self }

    /// Sets the primary and secondary styles of a subscription store's policy buttons.
    public func subscriptionStorePolicyForegroundStyle<S1: ShapeStyle, S2: ShapeStyle>(_ primary: S1, _ secondary: S2) -> some View { self }

    /// Adds a sign-in button to subscription stores inside this view. The store is empty, so no one signs in through it.
    public func subscriptionStoreSignInAction(_ action: (() -> Void)?) -> some View { self }

    /// Sets the view a subscription store's terms or privacy policy button shows.
    public func subscriptionStorePolicyDestination<Destination: View>(
        for policy: SubscriptionStorePolicyKind, @ViewBuilder destination: () -> Destination
    ) -> some View { self }

    /// Shows the App Store's subscription management. There is none, so the sheet
    /// closes as soon as it opens.
    public func manageSubscriptionsSheet(isPresented: Binding<Bool>) -> some View {
        closing(isPresented, "manageSubscriptionsSheet")
    }

    public func manageSubscriptionsSheet(isPresented: Binding<Bool>, subscriptionGroupID: String) -> some View {
        closing(isPresented, "manageSubscriptionsSheet")
    }

    /// Shows the App Store's offer code redemption. There is none: the sheet closes
    /// as soon as it opens and the completion gets `StoreKitError.unsupported`.
    public func offerCodeRedemption(isPresented: Binding<Bool>,
                                                onCompletion: @escaping (Result<Void, any Error>) -> Void = { _ in }) -> some View {
        closing(isPresented, "offerCodeRedemption") { onCompletion(.failure(StoreKitError.unsupported)) }
    }

    /// Shows the App Store's refund request for a transaction. There is none: the
    /// sheet closes as soon as it opens and `onDismiss` gets `.failed`.
    public func refundRequestSheet(
        for transactionID: Transaction.ID, isPresented: Binding<Bool>,
        onDismiss: ((Result<Transaction.RefundRequestStatus, Transaction.RefundRequestError>) -> Void)? = nil
    ) -> some View {
        closing(isPresented, "refundRequestSheet") { onDismiss?(.failure(.failed)) }
    }
}

/// A policy a subscription store links to.
public struct SubscriptionStorePolicyKind: Hashable, Sendable {
    let name: String
    public static let termsOfService = SubscriptionStorePolicyKind(name: "termsOfService")
    public static let privacyPolicy = SubscriptionStorePolicyKind(name: "privacyPolicy")
}

/// The icon a product view draws while its product loads: a rounded grey square.
public struct AutomaticProductPlaceholderIcon: View {
    public init() {}

    public var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.secondary.opacity(0.2))
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
    }
}
