import Dispatch
import Glibc

/// What `DispatchSource.makeFileSystemObjectSource` gives on iOS.
public protocol DispatchSourceFileSystemObject: AnyObject, Sendable {
    var handle: Int32 { get }
    var data: DispatchSource.FileSystemEvent { get }
    var mask: DispatchSource.FileSystemEvent { get }
    var isCancelled: Bool { get }
    func setEventHandler(handler: (() -> Void)?)
    func setCancelHandler(handler: (() -> Void)?)
    func resume()
    func activate()
    func suspend()
    func cancel()
}

extension DispatchSource {
    public static func makeFileSystemObjectSource(
        fileDescriptor: Int32, eventMask: FileSystemEvent, queue: DispatchQueue? = nil
    ) -> any DispatchSourceFileSystemObject {
        FileEvents(fileDescriptor, eventMask, queue)
    }
}

/// Hears of changes to an open file from inotify.
private final class FileEvents: DispatchSourceFileSystemObject, @unchecked Sendable {
    let handle: Int32
    let mask: DispatchSource.FileSystemEvent
    private(set) var data: DispatchSource.FileSystemEvent = []
    private let source: any DispatchSourceRead

    init(_ handle: Int32, _ mask: DispatchSource.FileSystemEvent, _ queue: DispatchQueue?) {
        (self.handle, self.mask) = (handle, mask)
        let events = inotify_init1(Int32(IN_NONBLOCK) | Int32(IN_CLOEXEC))
        inotify_add_watch(events, "/proc/self/fd/\(handle)", UInt32(IN_MODIFY | IN_ATTRIB | IN_MOVE_SELF | IN_DELETE_SELF))
        source = DispatchSource.makeReadSource(fileDescriptor: events, queue: queue)
        source.setCancelHandler { close(events) }
    }

    var isCancelled: Bool { source.isCancelled }
    func setEventHandler(handler: (() -> Void)?) {
        nonisolated(unsafe) let handler = handler
        source.setEventHandler { [unowned self] in
            data = read().intersection(mask)
            if !data.isEmpty { handler?() }
        }
    }
    func setCancelHandler(handler: (() -> Void)?) {
        nonisolated(unsafe) let handler = handler
        let events = Int32(source.handle)
        source.setCancelHandler {
            close(events)
            handler?()
        }
    }
    func resume() { source.resume() }
    func activate() { source.resume() }
    func suspend() { source.suspend() }
    func cancel() { source.cancel() }

    private func read() -> DispatchSource.FileSystemEvent {
        var found: DispatchSource.FileSystemEvent = []
        withUnsafeTemporaryAllocation(byteCount: 4096, alignment: 8) { buffer in
            while case let count = Glibc.read(Int32(source.handle), buffer.baseAddress!, buffer.count), count > 0 {
                var offset = 0
                while offset + 16 <= count {
                    let bits = Int32(bitPattern: buffer.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self))
                    if bits & Int32(IN_MODIFY) != 0 { found.formUnion([.write, .extend]) }
                    if bits & Int32(IN_MOVE_SELF) != 0 { found.insert(.rename) }
                    if bits & Int32(IN_DELETE_SELF) != 0 { found.insert(.delete) }
                    if bits & Int32(IN_ATTRIB) != 0 {
                        // While the file is open, losing its last name shows only here.
                        var status = stat()
                        found.insert(fstat(handle, &status) == 0 && status.st_nlink == 0 ? .delete : .attrib)
                    }
                    offset += 16 + Int(buffer.loadUnaligned(fromByteOffset: offset + 12, as: UInt32.self))
                }
            }
        }
        return found
    }
}
