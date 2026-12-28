import Foundation
@_spi(Resources) import SwiftUI

extension View {
    /// Shows no files. The app gets what it gets when the person taps Cancel, which is nothing.
    private func closing(_ isPresented: Binding<Bool>, _ call: String, _ cancelled: @escaping () -> Void = {}) -> some View {
        onChange(of: isPresented.wrappedValue, initial: true) {
            guard isPresented.wrappedValue else { return }
            SideEffects.reached(call, "no file browser opens, as if the person had cancelled it")
            isPresented.wrappedValue = false
            cancelled()
        }
    }
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View {
        closing(isPresented, "fileImporter")
    }
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool,
                             onCompletion: @escaping (Result<[URL], any Error>) -> Void) -> some View {
        closing(isPresented, "fileImporter")
    }
    public func fileImporter(isPresented: Binding<Bool>, allowedContentTypes: [UTType], allowsMultipleSelection: Bool,
                             onCompletion: @escaping (Result<[URL], any Error>) -> Void, onCancellation: @escaping () -> Void) -> some View {
        closing(isPresented, "fileImporter", onCancellation)
    }
    public func fileExporter<Document: FileDocument>(isPresented: Binding<Bool>, document: Document?, contentType: UTType, defaultFilename: String? = nil,
                                                     onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View {
        closing(isPresented, "fileExporter")
    }
    public func fileMover(isPresented: Binding<Bool>, file: URL?, onCompletion: @escaping (Result<URL, any Error>) -> Void) -> some View {
        closing(isPresented, "fileMover")
    }
}

public struct FileDocumentReadConfiguration {
    public let contentType: UTType
    public let file: FileWrapper
}
public struct FileDocumentWriteConfiguration {
    public let contentType: UTType
    public let existingFile: FileWrapper?
}
public protocol FileDocument {
    typealias ReadConfiguration = FileDocumentReadConfiguration
    typealias WriteConfiguration = FileDocumentWriteConfiguration
    static var readableContentTypes: [UTType] { get }
    static var writableContentTypes: [UTType] { get }
    init(configuration: ReadConfiguration) throws
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper
}
extension FileDocument {
    public static var writableContentTypes: [UTType] { readableContentTypes }
}

/// How a type travels to another app. A check sees only what was shared, so none of these is ever asked.
public protocol TransferRepresentation<Item>: Sendable { associatedtype Item }
extension TransferRepresentation {
    public func suggestedFileName(_ name: String) -> Self { self }
    public func suggestedFileName(_ name: @escaping @Sendable (Item) -> String?) -> Self { self }
}
public struct CodableRepresentation<Item: Codable & Sendable>: TransferRepresentation {
    public init(for type: Item.Type, contentType: UTType) {}
}
extension CodableRepresentation where Item: Transferable {
    public init(contentType: UTType) {}
}
public struct DataRepresentation<Item: Sendable>: TransferRepresentation {
    public init(contentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data, importing: @escaping @Sendable (Data) async throws -> Item) {}
    public init(exportedContentType: UTType, exporting: @escaping @Sendable (Item) async throws -> Data) {}
    public init(importedContentType: UTType, importing: @escaping @Sendable (Data) async throws -> Item) {}
}
public struct SentTransferredFile: Sendable { public init(_ file: URL, allowAccessingOriginalFile: Bool = false) {} }
public struct ReceivedTransferredFile: Sendable { public let file: URL }
public struct FileRepresentation<Item: Sendable>: TransferRepresentation {
    public init(exportedContentType: UTType, exporting: @escaping @Sendable (Item) async throws -> SentTransferredFile) {}
    public init(importedContentType: UTType, importing: @escaping @Sendable (ReceivedTransferredFile) async throws -> Item) {}
}
public struct ProxyRepresentation<Item: Sendable, Proxy: Sendable>: TransferRepresentation {
    public init(exporting: @escaping @Sendable (Item) async throws -> Proxy) {}
}

/// Several ways to send the same type.
public struct TransferRepresentations<Item: Sendable>: TransferRepresentation {}
extension TransferRepresentationBuilder {
    public static func buildExpression<Part: TransferRepresentation>(_ part: Part) -> Part where Part.Item == Item { part }
    public static func buildBlock<Part: TransferRepresentation>(_ part: Part) -> Part where Part.Item == Item { part }
    @_disfavoredOverload public static func buildBlock<each Part: TransferRepresentation>(_ part: repeat each Part) -> TransferRepresentations<Item> {
        TransferRepresentations()
    }
}

/// Foundation on Linux has none. This one holds a file or a folder in memory.
open class FileWrapper: @unchecked Sendable {
    public let regularFileContents: Data?
    public let fileWrappers: [String: FileWrapper]?
    open var filename, preferredFilename: String?
    public init(regularFileWithContents contents: Data) { (regularFileContents, fileWrappers) = (contents, nil) }
    public init(directoryWithFileWrappers children: [String: FileWrapper]) { (regularFileContents, fileWrappers) = (nil, children) }
    open var isRegularFile: Bool { regularFileContents != nil }
    open var isDirectory: Bool { fileWrappers != nil }
}
