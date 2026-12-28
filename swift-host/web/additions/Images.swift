import CCairo
import Foundation
import WebGraphics

func pngSurface(_ data: Data) -> OpaquePointer? {
    guard let info = _ImageFileInfo(data.prefix(24)), info.kind == .png,
          info.pixelHeight > 0, info.pixelWidth > 0, info.pixelWidth <= 16_777_216 / info.pixelHeight else { return nil }
    return data.withUnsafeBytes { bytes in
        var unread = bytes
        return cairo_image_surface_create_from_png_stream({ source, destination, length in
            guard let source, let destination else { return CAIRO_STATUS_READ_ERROR }
            let buffer = source.assumingMemoryBound(to: UnsafeRawBufferPointer.self)
            let count = Int(length)
            guard count <= buffer.pointee.count, let start = buffer.pointee.baseAddress else { return CAIRO_STATUS_READ_ERROR }
            UnsafeMutableRawPointer(destination).copyMemory(from: start, byteCount: count)
            buffer.pointee = UnsafeRawBufferPointer(rebasing: buffer.pointee.dropFirst(count))
            return CAIRO_STATUS_SUCCESS
        }, &unread)
    }
}
