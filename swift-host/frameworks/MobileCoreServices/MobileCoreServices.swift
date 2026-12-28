// Adapted from SwiftUIWeb: see swift-host/notices/SwiftUIWeb.txt.

/// Linux has no toll-free bridging.
public typealias CFString = String

public let kUTTypeItem: String = "public.item"
public let kUTTypeContent: String = "public.content"
public let kUTTypeData: String = "public.data"
public let kUTTypeText: String = "public.text"
public let kUTTypePlainText: String = "public.plain-text"
public let kUTTypeUTF8PlainText: String = "public.utf8-plain-text"
public let kUTTypeURL: String = "public.url"
public let kUTTypeFileURL: String = "public.file-url"
public let kUTTypeImage: String = "public.image"
public let kUTTypeJPEG: String = "public.jpeg"
public let kUTTypePNG: String = "public.png"
public let kUTTypeGIF: String = "com.compuserve.gif"
public let kUTTypeTIFF: String = "public.tiff"
public let kUTTypeBMP: String = "com.microsoft.bmp"
public let kUTTypeLivePhoto: String = "com.apple.live-photo"
public let kUTTypeMovie: String = "public.movie"
public let kUTTypeVideo: String = "public.video"
public let kUTTypeAudio: String = "public.audio"
public let kUTTypeMPEG4: String = "public.mpeg-4"
public let kUTTypeQuickTimeMovie: String = "com.apple.quicktime-movie"
public let kUTTypePDF: String = "com.adobe.pdf"
public let kUTTypeJSON: String = "public.json"
public let kUTTypeHTML: String = "public.html"
public let kUTTypeArchive: String = "public.archive"
public let kUTTypeZipArchive: String = "public.zip-archive"
public let kUTTypeVCard: String = "public.vcard"

// MARK: - Tags

public let kUTTagClassFilenameExtension: String = "public.filename-extension"
public let kUTTagClassMIMEType: String = "public.mime-type"

/// A string a Create or Copy function hands back. Apple's is an `Unmanaged<String>`; a
/// `String` is a Swift `String` here, so this carries it with the same two methods.
public struct _CFStringReturn: Sendable {
    let value: String
    public func takeRetainedValue() -> String { value }
    public func takeUnretainedValue() -> String { value }
}

/// The types the tag functions know: identifier, filename extensions, MIME types (the first of
/// each is the preferred one).
private let tagged: [(String, [String], [String])] = [
    ("public.plain-text", ["txt", "text"], ["text/plain"]),
    ("public.html", ["html", "htm"], ["text/html"]),
    ("public.comma-separated-values-text", ["csv"], ["text/csv"]),
    ("public.json", ["json"], ["application/json"]),
    ("public.xml", ["xml"], ["application/xml", "text/xml"]),
    ("public.rtf", ["rtf"], ["text/rtf"]),
    ("public.vcard", ["vcf", "vcard"], ["text/vcard"]),
    ("public.png", ["png"], ["image/png"]),
    ("public.jpeg", ["jpeg", "jpg", "jpe"], ["image/jpeg"]),
    ("com.compuserve.gif", ["gif"], ["image/gif"]),
    ("public.heic", ["heic"], ["image/heic"]),
    ("public.tiff", ["tiff", "tif"], ["image/tiff"]),
    ("com.microsoft.bmp", ["bmp"], ["image/bmp"]),
    ("org.webmproject.webp", ["webp"], ["image/webp"]),
    ("public.svg-image", ["svg"], ["image/svg+xml"]),
    ("com.adobe.pdf", ["pdf"], ["application/pdf"]),
    ("public.zip-archive", ["zip"], ["application/zip"]),
    ("org.gnu.gnu-zip-archive", ["gz", "gzip"], ["application/gzip"]),
    ("public.mpeg-4", ["mp4"], ["video/mp4"]),
    ("com.apple.quicktime-movie", ["mov", "qt"], ["video/quicktime"]),
    ("public.mp3", ["mp3"], ["audio/mpeg"]),
    ("public.mpeg-4-audio", ["m4a"], ["audio/mp4"]),
    ("com.microsoft.waveform-audio", ["wav"], ["audio/wav"]),
]

/// The type a tag names (`kUTTagClassFilenameExtension` or `kUTTagClassMIMEType`); a tag no
/// type here knows gets a dynamic identifier, as on Apple platforms.
public func UTTypeCreatePreferredIdentifierForTag(_ inTagClass: String, _ inTag: String, _ inConformingToUTI: String?) -> _CFStringReturn? {
    let tag = inTag.lowercased()
    let found: (String, [String], [String])?
    switch inTagClass {
    case kUTTagClassFilenameExtension: found = tagged.first { $0.1.contains(tag) }
    case kUTTagClassMIMEType: found = tagged.first { $0.2.contains(tag) }
    default: return nil
    }
    return _CFStringReturn(value: found?.0 ?? "dyn." + tag)
}

/// The type's preferred tag of the class; nil when none is known.
public func UTTypeCopyPreferredTagWithClass(_ inUTI: String, _ inTagClass: String) -> _CFStringReturn? {
    guard let entry = tagged.first(where: { $0.0 == inUTI }) else { return nil }
    switch inTagClass {
    case kUTTagClassFilenameExtension: return entry.1.first.map { _CFStringReturn(value: $0) }
    case kUTTagClassMIMEType: return entry.2.first.map { _CFStringReturn(value: $0) }
    default: return nil
    }
}

/// Whether two identifiers name the same type.
public func UTTypeEqual(_ inUTI1: String, _ inUTI2: String) -> Bool { inUTI1 == inUTI2 }
