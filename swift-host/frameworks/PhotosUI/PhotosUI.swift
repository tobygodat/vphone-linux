@_exported @_spi(Resources) import UIKit
@_spi(Resources) import SwiftUI

/// A photo that a person chose. The host has none, so an app never gets one.
public struct PhotosPickerItem: Hashable, Sendable {
    public let itemIdentifier: String?

    public func loadTransferable<T: Sendable>(type: T.Type) async throws -> T? { nil }
    @discardableResult
    public func loadTransferable<T: Sendable>(type: T.Type, completionHandler: @escaping @Sendable (Result<T?, any Error>) -> Void) -> Progress {
        completionHandler(.success(nil))
        return Progress(totalUnitCount: 0)
    }
}

public struct PHPickerFilter: Hashable, Sendable {
    private let names: [String]
    private init(_ names: String...) { self.names = names }
    private init(all names: [String]) { self.names = names }

    public static let images = Self("images"), videos = Self("videos"), livePhotos = Self("livePhotos"), screenshots = Self("screenshots")
    public static func any(of filters: [Self]) -> Self { Self(all: ["any"] + filters.flatMap(\.names)) }
    public static func all(of filters: [Self]) -> Self { Self(all: ["all"] + filters.flatMap(\.names)) }
    public static func not(_ filter: Self) -> Self { Self(all: ["not"] + filter.names) }
}

public final class PHPhotoLibrary: Sendable {
    private static let library = PHPhotoLibrary()
    public static func shared() -> PHPhotoLibrary { library }
}

/// A button that opens an empty library, which a person can only cancel.
@preconcurrency @MainActor
public struct PhotosPicker: View {
    @State private var isOpen = false
    private let label: Group

    public init(
        selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, photoLibrary: PHPhotoLibrary = .shared(),
        @ViewBuilder label: () -> Group
    ) { self.label = label() }
    public init(
        selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, matching filter: PHPickerFilter? = nil,
        photoLibrary: PHPhotoLibrary = .shared(), @ViewBuilder label: () -> Group
    ) { self.label = label() }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, photoLibrary: PHPhotoLibrary = .shared()
    ) { label = Group(any: Text(String(title))) }
    @_disfavoredOverload public init(
        _ title: some StringProtocol, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, matching filter: PHPickerFilter? = nil,
        photoLibrary: PHPhotoLibrary = .shared()
    ) { label = Group(any: Text(String(title))) }

    public var body: some View {
        Button { isOpen = true } label: { label }.sheet(isPresented: $isOpen) { EmptyLibrary() }
    }
}

extension View {
    public func photosPicker(
        isPresented: Binding<Bool>, selection: Binding<PhotosPickerItem?>, matching filter: PHPickerFilter? = nil, photoLibrary: PHPhotoLibrary = .shared()
    ) -> some View { sheet(isPresented: isPresented) { EmptyLibrary() } }
    public func photosPicker(
        isPresented: Binding<Bool>, selection: Binding<[PhotosPickerItem]>, maxSelectionCount: Int? = nil, matching filter: PHPickerFilter? = nil,
        photoLibrary: PHPhotoLibrary = .shared()
    ) -> some View { sheet(isPresented: isPresented) { EmptyLibrary() } }
}

private struct EmptyLibrary: UIViewControllerRepresentable {
    final class Controller: _PlaceholderController {
        override func viewDidLoad() {
            super.viewDidLoad()
            (placeholder.name, placeholder.button) = ("Photos", ("Cancel", { [unowned self] in closeScreen() }))
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            SideEffects.reached("PhotosPicker", "there are no photos")
        }
    }
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}
}
