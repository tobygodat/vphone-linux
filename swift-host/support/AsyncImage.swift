import Foundation
import FoundationNetworking
@_spi(Resources) import SwiftUI
import UIKit

public enum AsyncImagePhase: Sendable {
    case empty
    case success(Image)
    case failure(any Error)

    public var image: Image? { if case .success(let image) = self { image } else { nil } }
    public var error: (any Error)? { if case .failure(let error) = self { error } else { nil } }
}

/// Loads a picture with the shared session, so the answers of `--responses` are its pictures.
@preconcurrency @MainActor
public struct AsyncImage: View {
    @State private var phase = AsyncImagePhase.empty
    private let url: URL?
    private let scale: CGFloat
    private let content: (AsyncImagePhase) -> Group

    public init(url: URL?, scale: CGFloat = 1, transaction: Transaction = Transaction(), @ViewBuilder content: @escaping (AsyncImagePhase) -> Group) {
        (self.url, self.scale, self.content) = (url, scale, content)
    }
    public init(
        url: URL?, scale: CGFloat = 1, @ViewBuilder content: @escaping (Image) -> Group, @ViewBuilder placeholder: @escaping () -> Group
    ) {
        self.init(url: url, scale: scale) { phase in
            if let image = phase.image { content(image) } else { placeholder() }
        }
    }
    /// For closures that an app passes on, which already return a view of their own type.
    @_disfavoredOverload public init(
        url: URL?, scale: CGFloat = 1, transaction: Transaction = Transaction(), content: @escaping (AsyncImagePhase) -> some View
    ) {
        self.init(url: url, scale: scale, transaction: transaction) { (phase: AsyncImagePhase) -> Group in Group(any: content(phase)) }
    }
    @_disfavoredOverload public init(
        url: URL?, scale: CGFloat = 1, content: @escaping (Image) -> some View, placeholder: @escaping () -> some View
    ) {
        self.init(url: url, scale: scale, transaction: Transaction()) { (phase: AsyncImagePhase) -> Group in
            if let image = phase.image { Group(any: content(image)) } else { Group(any: placeholder()) }
        }
    }
    public init(url: URL?, scale: CGFloat = 1) {
        self.init(url: url, scale: scale) { $0 } placeholder: { Color(white: 0.5, opacity: 0.18) }
    }

    public var body: some View {
        content(phase).task(id: url) {
            phase = .empty
            guard let url else { return }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let picture = UIImage(data: data, scale: scale) else { throw URLError(.cannotDecodeContentData) }
                phase = .success(Image(uiImage: picture))
            } catch {
                if !Task.isCancelled { phase = .failure(error) }
            }
        }
    }
}
