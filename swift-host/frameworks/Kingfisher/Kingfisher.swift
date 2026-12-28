import FoundationNetworking
import VPhoneRemoteImages
@_spi(Resources) import SwiftUI
@_exported import UIKit

// The names of Kingfisher (https://github.com/onevcat/Kingfisher) that apps use most, over this host's own loader.
// None of the package's code is here.

public enum CacheType: Sendable {
    case none, memory, disk
    public var cached: Bool { self != .none }
}

public enum KingfisherError: Error {
    public enum ResponseErrorReason: Sendable {
        case URLSessionError(error: any Error)
        case invalidHTTPStatusCode(response: HTTPURLResponse)
    }
    public enum ProcessorErrorReason: Sendable { case processingFailed }
    public enum ImageSettingErrorReason: Sendable { case emptySource }

    case responseError(reason: ResponseErrorReason)
    case processorError(reason: ProcessorErrorReason)
    case imageSettingError(reason: ImageSettingErrorReason)

    init(_ failure: _RemotePicture.Failure?) {
        self = switch failure {
        case .session(let error): .responseError(reason: .URLSessionError(error: error))
        case .status(let response): .responseError(reason: .invalidHTTPStatusCode(response: response))
        case .notAPicture: .processorError(reason: .processingFailed)
        case nil: .imageSettingError(reason: .emptySource)
        }
    }
}

extension KingfisherError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .responseError(.URLSessionError(let error)): "A URL session error happened. The underlying error: \(error)"
        case .responseError(.invalidHTTPStatusCode(let response)): "The HTTP status code in response is invalid. Code: \(response.statusCode), response: \(response)"
        case .processorError: "Processing image failed. The data is not a picture that this host reads."
        case .imageSettingError: "The input resource is empty."
        }
    }
}

public struct RetrieveImageResult: Sendable {
    public let image: UIImage
    public let cacheType: CacheType
    public let data: @Sendable () -> Data?

    init(_ picture: _RemotePicture) {
        image = picture.image
        cacheType = switch picture.origin { case .network: .none; case .memory: .memory; case .disk: .disk }
        data = { picture.data }
    }
}

public final class KingfisherManager: Sendable {
    public static let shared = KingfisherManager()
    public var cache: ImageCache { .default }

    public func retrieveImage(with url: URL) async throws -> RetrieveImageResult {
        do { return RetrieveImageResult(try await _RemotePictures.shared.load(url)) }
        catch { throw KingfisherError(error as? _RemotePicture.Failure ?? .session(error)) }
    }
}

public final class ImageCache: Sendable {
    public static let `default` = ImageCache()

    public var diskStorageSize: UInt { get async throws { UInt(_RemotePictures.shared.diskSize) } }
    public func calculateDiskStorageSize(completion handler: @escaping (Result<UInt, KingfisherError>) -> Void) {
        later { handler(.success(UInt(_RemotePictures.shared.diskSize))) }
    }
    public func clearMemoryCache() { _RemotePictures.shared.clearMemory() }
    public func clearDiskCache(completion handler: (() -> Void)? = nil) {
        _RemotePictures.shared.clearDisk()
        if let handler { later(handler) }
    }
    public func clearCache(completion handler: (() -> Void)? = nil) {
        clearMemoryCache()
        clearDiskCache(completion: handler)
    }

    /// Kingfisher calls back on the main queue.
    private func later(_ action: @escaping () -> Void) {
        nonisolated(unsafe) let action = action
        DispatchQueue.main.async { action() }
    }
}

@preconcurrency @MainActor
public struct KFImage: View {
    private var options: _RemoteOptions
    public var body: some View { _RemoteImage(options) }

    public init(_ url: URL?) { self.init(url, cacheKey: nil) }
    private init(_ url: URL?, cacheKey: String?) { options = _RemoteOptions(url, key: cacheKey) }
    public static func url(_ url: URL?, cacheKey: String? = nil) -> KFImage { KFImage(url, cacheKey: cacheKey) }

    private func with(_ change: (inout _RemoteOptions) -> Void) -> KFImage {
        var copy = self
        change(&copy.options)
        return copy
    }

    public func resizable() -> KFImage { with { $0.isResizable = true } }
    public func renderingMode(_ mode: Image.TemplateRenderingMode?) -> KFImage { configure { $0.renderingMode(mode) } }
    public func configure(_ block: @escaping (Image) -> Image) -> KFImage { with { $0.changes.append(block) } }

    public func placeholder(@ViewBuilder _ content: @escaping () -> Group) -> KFImage { with { $0.placeholder = content } }
    @_disfavoredOverload public func placeholder(_ content: @escaping () -> some View) -> KFImage { with { $0.placeholder = { Group(any: content()) } } }
    public func onFailureView(@ViewBuilder _ content: @escaping () -> Group) -> KFImage { with { $0.failureView = content } }
    @_disfavoredOverload public func onFailureView(_ content: @escaping () -> some View) -> KFImage { with { $0.failureView = { Group(any: content()) } } }

    public func onSuccess(_ block: ((RetrieveImageResult) -> Void)?) -> KFImage {
        with { $0.succeeded = block.map { block in { block(RetrieveImageResult($0)) } } }
    }
    public func onFailure(_ block: ((KingfisherError) -> Void)?) -> KFImage {
        with { $0.failed = block.map { block in { block(KingfisherError($0)) } } }
    }
    public func fade(duration: TimeInterval) -> KFImage { with { $0.fade = duration } }
    /// A load goes on after the view is gone. Its picture is then in the cache either way.
    public func cancelOnDisappear(_ flag: Bool) -> KFImage { self }
}
