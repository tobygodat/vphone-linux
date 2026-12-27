@_exported import Foundation
@_spi(Resources) import SwiftUI

@_spi(Resources) public func reportResource(_ problem: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { rejectResource(problem) } }
    else { Task { @MainActor in rejectResource(problem) } }
}

public struct ColorResource: Hashable, Sendable {
    let name: String
    public init(name: String) { self.name = name }
    public init(name: String, bundle: Bundle) { self.init(name: name) }
}

public struct ImageResource: Hashable, Sendable {
    let name: String
    public init(name: String) { self.name = name }
    public init(name: String, bundle: Bundle) { self.init(name: name) }
}

private struct Catalog: Decodable, Sendable {
    struct Picture: Decodable, Sendable {
        let file: String
        let width: Double
        let height: Double
        let template: Bool
    }

    var colors: [String: String] = [:]
    var images: [String: Picture] = [:]
    var problems: [String: [String: String]] = [:]

    static let main: Catalog = {
        guard let url = Bundle.main.url(forResource: "vphone-assets", withExtension: "json") else { return Catalog() }
        do { return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)) }
        catch {
            reportResource("Cannot read the app's asset list: \(error)")
            return Catalog()
        }
    }()

    /// A name that may be missing, as in `UIImage(named:)`. Other bundles have no assets here.
    static func look<Value>(_ name: String, kind: String, in values: KeyPath<Catalog, [String: Value]>, bundle: Bundle?) -> Value? {
        if let value = main[keyPath: values][name], bundle == nil || bundle == .main { return value }
        guard bundle != nil && bundle != .main || main.problems[kind]?[name] != nil else { return nil }
        return find(name, kind: kind, in: values, bundle: bundle)
    }

    static func find<Value>(_ name: String, kind: String, in values: KeyPath<Catalog, [String: Value]>, bundle: Bundle?) -> Value? {
        if let bundle, bundle != .main {
            reportResource("\(kind) \(name.debugDescription): only assets in Bundle.main are available.")
            return nil
        }
        let values = main[keyPath: values]
        if let value = values[name] { return value }
        if let problem = main.problems[kind]?[name] {
            reportResource("Cannot load \(kind) \(name.debugDescription): \(problem)")
        } else {
            let close = values.keys.sorted().first { $0.lowercased() == name.lowercased() }
            reportResource("No \(kind) named \(name.debugDescription) in the app's assets."
                + (close.map { " Did you mean \($0.debugDescription)?" } ?? ""))
        }
        return nil
    }
}

extension Color {
    public init(_ name: String, bundle: Bundle? = nil) {
        guard let value = Catalog.find(name, kind: "color", in: \.colors, bundle: bundle) else {
            self = .primary
            return
        }
        self.init(hex: value)
    }

    public init(_ resource: ColorResource) { self.init(resource.name) }

    /// Nil if the app has no color with this name.
    @_spi(Resources) public static func inCatalog(_ name: String, bundle: Bundle?) -> Color? {
        Catalog.look(name, kind: "color", in: \.colors, bundle: bundle).map { Color(hex: $0) }
    }
}

extension Image {
    public init(_ name: String, bundle: Bundle? = nil) {
        guard !name.isEmpty, let picture = Catalog.find(name, kind: "image", in: \.images, bundle: bundle) else {
            self.init(systemName: name)
            return
        }
        self.init(name: name, file: picture.file, width: picture.width, height: picture.height,
                  template: picture.template)
    }

    public init(_ name: String, bundle: Bundle? = nil, label: Text) { self.init(name, bundle: bundle) }
    public init(decorative name: String, bundle: Bundle? = nil) { self.init(name, bundle: bundle) }
    public init(_ resource: ImageResource) { self.init(resource.name) }
    public init(decorative resource: ImageResource) { self.init(resource.name) }
}

/// An image of the catalog as data, for UIImage.
@_spi(Resources) public struct CatalogImage: Sendable {
    public let name: String
    /// "light|dark" if the two differ.
    public let file: String
    public var fileShown: String {
        let files = file.split(separator: "|")
        return String(Appearance.isDark ? files.last! : files[0])
    }
    public let size: CGSize
    public let isTemplate: Bool

    /// Nil if the app has no image with this name.
    public init?(_ name: String, bundle: Bundle?) {
        guard let picture = Catalog.look(name, kind: "image", in: \.images, bundle: bundle) else { return nil }
        self.name = name
        file = picture.file
        size = CGSize(width: picture.width, height: picture.height)
        isTemplate = picture.template
    }
    public init?(_ resource: ImageResource) { self.init(resource.name, bundle: nil) }
}

extension Label {
    @_disfavoredOverload public init(_ title: String, image: String) {
        self.init { Text(title) } icon: { Image(image) }
    }
    @_disfavoredOverload public init(_ title: String, image: ImageResource) {
        self.init { Text(title) } icon: { Image(image) }
    }
}
