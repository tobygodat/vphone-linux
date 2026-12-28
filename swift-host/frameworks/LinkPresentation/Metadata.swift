@_exported import Foundation
@_spi(Resources) import SwiftUI

/// Holds one item with its type. Nothing else on this host offers items to an app.
open class NSItemProvider: NSObject, @unchecked Sendable {
    private let item: (any NSSecureCoding)?
    private let type: String?
    open var suggestedName: String?

    public override init() { (item, type) = (nil, nil) }
    public init(item: (any NSSecureCoding)?, typeIdentifier: String?) { (self.item, type) = (item, typeIdentifier) }

    open var registeredTypeIdentifiers: [String] { type.map { [$0] } ?? [] }
    open func hasItemConformingToTypeIdentifier(_ identifier: String) -> Bool { type == identifier }
    open func loadItem(forTypeIdentifier identifier: String, options: [AnyHashable: Any]? = nil) async throws -> any NSSecureCoding {
        guard type == identifier, let item else { throw CocoaError(.featureUnsupported) }
        return item
    }
}

/// What a link preview shows. An archive keeps the texts and links, not the pictures.
open class LPLinkMetadata: NSObject, NSSecureCoding, @unchecked Sendable {
    open var originalURL: URL?
    open var url: URL?
    open var title: String?
    open var iconProvider: NSItemProvider?
    open var imageProvider: NSItemProvider?
    open var videoProvider: NSItemProvider?
    open var remoteVideoURL: URL?

    public override init() { super.init() }

    public static var supportsSecureCoding: Bool { true }
    public required init?(coder: NSCoder) {
        func text(_ key: String) -> String? {
            // On Linux a missing value is an error for the whole archive.
            coder.containsValue(forKey: key) ? coder.decodeObject(of: NSString.self, forKey: key)?._bridgeToSwift() : nil
        }
        title = text("title")
        (originalURL, url, remoteVideoURL) = (text("originalURL").flatMap(URL.init), text("url").flatMap(URL.init), text("remoteVideoURL").flatMap(URL.init))
        super.init()
    }
    open func encode(with coder: NSCoder) {
        for (key, value) in [("title", title), ("originalURL", originalURL?.absoluteString), ("url", url?.absoluteString),
                             ("remoteVideoURL", remoteVideoURL?.absoluteString)] {
            if let value { coder.encode(NSString(string: value), forKey: key) }
        }
    }
}

public let LPErrorDomain = "LPErrorDomain"
public struct LPError: Error, Hashable, Sendable, CustomNSError {
    public enum Code: Int, Sendable { case unknown = 1, metadataFetchFailed, metadataFetchCancelled, metadataFetchTimedOut, metadataFetchNotAllowed }
    public let code: Code
    public init(_ code: Code) { self.code = code }
    public static var errorDomain: String { LPErrorDomain }
    public var errorCode: Int { code.rawValue }
    public static let unknown = Code.unknown, metadataFetchFailed = Code.metadataFetchFailed, metadataFetchCancelled = Code.metadataFetchCancelled
    public static let metadataFetchTimedOut = Code.metadataFetchTimedOut, metadataFetchNotAllowed = Code.metadataFetchNotAllowed
}
public func ~= (code: LPError.Code, error: any Error) -> Bool { (error as? LPError)?.code == code }

/// Fails as an iPhone without a network does, so no page is ever read.
open class LPMetadataProvider: NSObject, @unchecked Sendable {
    open var shouldFetchSubresources = true
    open var timeout: TimeInterval = 30
    public override init() { super.init() }

    open func startFetchingMetadata(for url: URL) async throws -> LPLinkMetadata {
        await SideEffects.reached("LPMetadataProvider", "no page is loaded, as without a network")
        throw LPError(.metadataFetchFailed)
    }
    open func startFetchingMetadata(for url: URL, completionHandler: @escaping @Sendable (LPLinkMetadata?, (any Error)?) -> Void) {
        Task {
            do { completionHandler(try await startFetchingMetadata(for: url), nil) } catch { completionHandler(nil, error) }
        }
    }
    open func cancel() {}
}
