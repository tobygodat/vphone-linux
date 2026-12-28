import FoundationNetworking
@_exported import UIKit
@_exported import SwiftUI

/// What the picture packages share: one loader with a cache in memory, and the view that shows what it brings.
public struct _RemotePicture: Sendable {
    public enum Origin: Sendable { case network, memory, disk }
    public enum Failure: Error { case session(any Error), status(HTTPURLResponse), notAPicture }

    public let image: UIImage
    public let data: Data
    public let origin: Origin
}

/// Pictures come from the shared session, so the answers of `--responses` are its pictures. The disk cache is a second
/// store in memory, empty at each launch.
public final class _RemotePictures: @unchecked Sendable {
    public static let shared = _RemotePictures()

    private let lock = NSLock()
    private var memory: [String: _RemotePicture] = [:]
    private var disk: [String: _RemotePicture] = [:]
    private var running: [String: Task<_RemotePicture, any Error>] = [:]

    public var diskSize: Int { lock.withLock { disk.values.reduce(0) { $0 + $1.data.count } } }
    public func clearMemory() { lock.withLock { memory = [:] } }
    public func clearDisk() { lock.withLock { disk = [:] } }

    /// A picture that several views ask for at once is requested once.
    public func load(_ url: URL, key: String? = nil) async throws -> _RemotePicture {
        let key = key ?? url.absoluteString
        let (found, task) = lock.withLock { () -> (_RemotePicture?, Task<_RemotePicture, any Error>?) in
            if let picture = memory[key] { return (_RemotePicture(image: picture.image, data: picture.data, origin: .memory), nil) }
            if let picture = disk[key] {
                memory[key] = picture
                return (_RemotePicture(image: picture.image, data: picture.data, origin: .disk), nil)
            }
            if let task = running[key] { return (nil, task) }
            let task = Task { try await self.fetch(url, key: key) }
            running[key] = task
            return (nil, task)
        }
        if let found { return found }
        return try await task!.value
    }

    private func fetch(_ url: URL, key: String) async throws -> _RemotePicture {
        do {
            let picture = try await download(url)
            lock.withLock { (memory[key], disk[key], running[key]) = (picture, picture, nil) }
            return picture
        } catch {
            lock.withLock { running[key] = nil }
            throw error
        }
    }

    private func download(_ url: URL) async throws -> _RemotePicture {
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(from: url) }
        catch { throw _RemotePicture.Failure.session(error) }
        if let response = response as? HTTPURLResponse, !(200..<400).contains(response.statusCode) { throw _RemotePicture.Failure.status(response) }
        guard let image = UIImage(data: data) else { throw _RemotePicture.Failure.notAPicture }
        return _RemotePicture(image: image, data: data, origin: .network)
    }
}

/// The view behind `KFImage` and `WebImage`, which set its options.
@preconcurrency @MainActor
public struct _RemoteImage: View {
    /// Belongs to one address, so that a view with a new one does not show the old picture.
    private struct Outcome {
        let url: URL
        let picture: _RemotePicture?
    }
    @State private var outcome: Outcome?

    let url: URL?
    let key: String?
    public var isResizable = false
    public var changes: [(Image) -> Image] = []
    public var placeholder: (() -> Group)?
    public var failureView: (() -> Group)?
    public var indicator: (() -> Group)?
    public var fade: Double?
    public var succeeded: ((_RemotePicture) -> Void)?
    /// Gets nil when there is no address.
    public var failed: ((_RemotePicture.Failure?) -> Void)?

    public init(_ url: URL?, key: String? = nil) { (self.url, self.key) = (url, key) }

    public var body: some View {
        let current = outcome.flatMap { $0.url == url ? $0 : nil }
        return Group {
            if let picture = current?.picture {
                shown(picture).transition(.opacity)
            } else if current != nil || url == nil, let failureView {
                ZStack { failureView() }
            } else {
                ZStack {
                    if let placeholder { placeholder() } else { Color.clear }
                    if current == nil, url != nil, let indicator { indicator() }
                }
            }
        }
        .task(id: url) { await load() }
    }

    @ViewBuilder private func shown(_ picture: _RemotePicture) -> some View {
        let image = changes.reduce(Image(uiImage: picture.image)) { $1($0) }
        if isResizable { image.resizable() } else { image }
    }

    private func load() async {
        guard let url else {
            failed?(nil)
            return
        }
        if outcome?.url != url { outcome = nil }
        do {
            let picture = try await _RemotePictures.shared.load(url, key: key)
            guard !Task.isCancelled else { return }
            if let fade, picture.origin == .network {
                withAnimation(.linear(duration: fade)) { outcome = Outcome(url: url, picture: picture) }
            } else {
                outcome = Outcome(url: url, picture: picture)
            }
            succeeded?(picture)
        } catch {
            guard !Task.isCancelled else { return }
            outcome = Outcome(url: url, picture: nil)
            failed?(error as? _RemotePicture.Failure ?? .session(error))
        }
    }
}
