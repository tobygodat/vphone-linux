@_exported import Foundation
@_spi(Resources) import SwiftUI
import UniformTypeIdentifiers

/// Offers one thing in one or more types. It is all in this app, so what is asked for is there at once, before a `load` call returns.
open class NSItemProvider: NSObject, @unchecked Sendable {
    public enum RepresentationVisibility: Int, Sendable { case all, team, group, ownProcess }
    public struct FileOptions: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let openInPlace = Self(rawValue: 1)
    }
    private enum Form {
        case item(any NSSecureCoding)
        case data((@escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress?)
        case file((@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?)
    }
    private var forms: [(type: String, form: Form)] = []
    /// The thing itself: an object, or a value that `draggable` carries.
    private var object: Any?
    open var suggestedName: String?

    public override init() { super.init() }
    public init(item: (any NSSecureCoding)?, typeIdentifier: String?) {
        super.init()
        if let item, let typeIdentifier { forms = [(typeIdentifier, .item(item))] }
        object = item
    }
    /// Texts and addresses also come as data. A picture comes only as the object.
    public init(object: NSObject) {
        super.init()
        registerObject(object, visibility: .all)
    }
    public init?(contentsOf url: URL?) {
        guard let url else { return nil }
        super.init()
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        forms = [(type.identifier, .file { done in
            done(url, false, nil)
            return nil
        }), (UTType.fileURL.identifier, .item(url as NSURL))]
        suggestedName = url.lastPathComponent
    }
    init(value: Any) {
        super.init()
        switch value {
        case let text as String: registerObject(text as NSString, visibility: .all)
        case let url as URL: registerObject(url as NSURL, visibility: .all)
        default: forms = [(UTType.data.identifier, .data { done in
            done(nil, CocoaError(.featureUnsupported))
            return nil
        })]
        }
        object = value
    }

    open func registerObject(_ object: NSObject, visibility: RepresentationVisibility) {
        self.object = object
        func add(_ type: UTType, _ data: Data?) {
            forms.append((type.identifier, .data { done in
                done(data, data == nil ? CocoaError(.featureUnsupported) : nil)
                return nil
            }))
        }
        switch object {
        case let text as NSString: add(.utf8PlainText, Data(text._bridgeToSwift().utf8))
        case let url as NSURL:
            let url = url as URL
            add(url.isFileURL ? .fileURL : .url, Data(url.absoluteString.utf8))
        default: add("\(Swift.type(of: object))".hasSuffix("Image") ? .image : .data, nil)
        }
    }
    open func registerDataRepresentation(
        forTypeIdentifier type: String, visibility: RepresentationVisibility,
        loadHandler: @escaping (@escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress?
    ) { forms.append((type, .data(loadHandler))) }
    public func registerDataRepresentation(
        for type: UTType, visibility: RepresentationVisibility = .all,
        loadHandler: @escaping (@escaping @Sendable (Data?, (any Error)?) -> Void) -> Progress?
    ) { forms.append((type.identifier, .data(loadHandler))) }
    open func registerFileRepresentation(
        forTypeIdentifier type: String, fileOptions: FileOptions = [], visibility: RepresentationVisibility,
        loadHandler: @escaping (@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?
    ) { forms.append((type, .file(loadHandler))) }
    public func registerFileRepresentation(
        for type: UTType, visibility: RepresentationVisibility = .all, openInPlace: Bool = false,
        loadHandler: @escaping (@escaping @Sendable (URL?, Bool, (any Error)?) -> Void) -> Progress?
    ) { forms.append((type.identifier, .file(loadHandler))) }

    open var registeredTypeIdentifiers: [String] { forms.map(\.type) }
    public var registeredContentTypes: [UTType] { forms.compactMap { UTType($0.type) } }
    open func hasItemConformingToTypeIdentifier(_ identifier: String) -> Bool { form(identifier) != nil }
    private func form(_ identifier: String) -> Form? {
        forms.first { $0.type == identifier }?.form ?? forms.first { form in
            guard let own = UTType(form.type), let wanted = UTType(identifier) else { return false }
            return own.conforms(to: wanted)
        }?.form
    }

    @discardableResult open func loadDataRepresentation(
        forTypeIdentifier identifier: String, completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void
    ) -> Progress {
        switch form(identifier) {
        case .data(let load): return load(completionHandler) ?? Progress(totalUnitCount: 1)
        case .file(let load):
            return load { url, _, error in
                guard let url else { return completionHandler(nil, error) }
                do { completionHandler(try Data(contentsOf: url), nil) } catch { completionHandler(nil, error) }
            } ?? Progress(totalUnitCount: 1)
        case .item(let item as NSData): completionHandler(item as Data, nil)
        case .item(let item as NSString): completionHandler(Data(item._bridgeToSwift().utf8), nil)
        case .item(let item as NSURL): completionHandler(Data((item as URL).absoluteString.utf8), nil)
        default: completionHandler(nil, CocoaError(.featureUnsupported))
        }
        return Progress(totalUnitCount: 1)
    }
    @discardableResult public func loadDataRepresentation(
        for type: UTType, completionHandler: @escaping @Sendable (Data?, (any Error)?) -> Void
    ) -> Progress { loadDataRepresentation(forTypeIdentifier: type.identifier, completionHandler: completionHandler) }

    /// As on iOS, the file is a copy that is gone after the handler.
    @discardableResult open func loadFileRepresentation(
        forTypeIdentifier identifier: String, completionHandler: @escaping @Sendable (URL?, (any Error)?) -> Void
    ) -> Progress {
        let name = suggestedName ?? "item"
        return loadDataRepresentation(forTypeIdentifier: identifier) { data, error in
            guard let data else { return completionHandler(nil, error) }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent((name as NSString).lastPathComponent)
                try data.write(to: file)
                completionHandler(file, nil)
            } catch { completionHandler(nil, error) }
        }
    }

    open func loadItem(
        forTypeIdentifier identifier: String, options: [AnyHashable: Any]? = nil, completionHandler: (@Sendable ((any NSSecureCoding)?, (any Error)?) -> Void)?
    ) {
        if case .item(let item) = form(identifier) { completionHandler?(item, nil) } else {
            loadDataRepresentation(forTypeIdentifier: identifier) { data, error in completionHandler?(data.map { $0 as NSData }, error) }
        }
    }
    open func loadItem(forTypeIdentifier identifier: String, options: [AnyHashable: Any]? = nil) async throws -> any NSSecureCoding {
        struct Answer: @unchecked Sendable { let result: Result<any NSSecureCoding, any Error> }
        let answer: Answer = await withCheckedContinuation { next in
            loadItem(forTypeIdentifier: identifier, options: options) { item, error in
                next.resume(returning: Answer(result: item.map { .success($0) } ?? .failure(error ?? CocoaError(.featureUnsupported))))
            }
        }
        return try answer.result.get()
    }

    public func canLoadObject<Value>(ofClass type: Value.Type) -> Bool { value(type) != nil }
    @discardableResult public func loadObject<Value>(ofClass type: Value.Type, completionHandler: @escaping @Sendable (Value?, (any Error)?) -> Void) -> Progress {
        let value = value(type)
        completionHandler(value, value == nil ? CocoaError(.featureUnsupported) : nil)
        return Progress(totalUnitCount: 1)
    }
    private func value<Value>(_ type: Value.Type) -> Value? {
        if let object = object as? Value { return object }
        switch object {
        case let text as NSString: return text._bridgeToSwift() as? Value
        case let url as NSURL: return (url as URL) as? Value
        case let text as String: return (text as NSString) as? Value
        case let url as URL: return (url as NSURL) as? Value
        default: return nil
        }
    }
    @discardableResult public func loadTransferable<Value: Transferable>(
        type: Value.Type, completionHandler: @escaping @Sendable (Result<Value, any Error>) -> Void
    ) -> Progress {
        completionHandler(value(type).map { .success($0) } ?? .failure(CocoaError(.featureUnsupported)))
        return Progress(totalUnitCount: 1)
    }
}

@_spi(Resources) extension NSItemProvider: DragCarrier {
    public func carried<Value: Transferable>(as type: Value.Type) -> Value? { value(type) }
}
