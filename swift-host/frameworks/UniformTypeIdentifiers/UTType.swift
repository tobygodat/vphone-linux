// Adapted from SwiftUIWeb: see swift-host/notices/SwiftUIWeb.txt.
import Foundation

/// A uniform type identifier.
public struct UTType: Hashable, Sendable, CustomStringConvertible {
    public let identifier: String
    /// The type with the identifier, or nil if nobody declares it, as in Apple's recording TypeValues. The host doesn't read
    /// which types an app declares, so any name outside `public.` that looks like an identifier counts as declared.
    public init?(_ identifier: String) {
        guard identifier.contains("."), !identifier.contains(" ") else { return nil }
        if identifier.hasPrefix("public."), Self.descriptions[identifier] == nil, !Self.otherPublic.contains(identifier) { return nil }
        self.identifier = identifier
    }
    /// Types of the system without a constant or a description here.
    private static let otherPublic: Set<String> = [
        "public.xml", "public.3gpp", "public.3gpp2", "public.aifc-audio", "public.au-audio", "public.ulaw-audio", "public.ac3-audio",
        "public.enhanced-ac3-audio", "public.mp2", "public.dv-movie", "public.jpeg-2000", "public.jpeg-standard", "public.heic-standard",
        "public.heif-standard", "public.avif", "public.avci", "public.truetype-font", "public.truetype-ttf-font", "public.truetype-collection-font",
        "public.opentype-font", "public.xhtml", "public.symlink", "public.object-code", "public.unix-executable", "public.case-insensitive-text",
        "public.filename-extension", "public.mime-type", "public.url-name", "public.phone-number", "public.contact", "public.message",
    ]
    /// The type with an identifier the SDK declares itself (its constants, MIME and drag lookups).
    init(declared identifier: String) { self.identifier = identifier }
    /// A type the app declares (its Info.plist's exported types on iOS; here the identifier).
    public init(exportedAs identifier: String, conformingTo parentType: UTType? = nil) { self.identifier = identifier }
    /// A type another app declares, which this one uses.
    public init(importedAs identifier: String, conformingTo parentType: UTType? = nil) { self.identifier = identifier }

    public static let item = UTType(declared: "public.item")
    public static let data = UTType(declared: "public.data")
    public static let content = UTType(declared: "public.content")
    public static let text = UTType(declared: "public.text")
    public static let plainText = UTType(declared: "public.plain-text")
    public static let utf8PlainText = UTType(declared: "public.utf8-plain-text")
    public static let url = UTType(declared: "public.url")
    public static let fileURL = UTType(declared: "public.file-url")
    public static let json = UTType(declared: "public.json")
    public static let image = UTType(declared: "public.image")
    public static let png = UTType(declared: "public.png")
    public static let jpeg = UTType(declared: "public.jpeg")
    public static let pdf = UTType(declared: "com.adobe.pdf")
    public static let html = UTType(declared: "public.html")
    public static let rtf = UTType(declared: "public.rtf")
    public static let commaSeparatedText = UTType(declared: "public.comma-separated-values-text")
    public static let folder = UTType(declared: "public.folder")
    public static let directory = UTType(declared: "public.directory")
    public static let compositeContent = UTType(declared: "public.composite-content")
    public static let utf16PlainText = UTType(declared: "public.utf16-plain-text")
    public static let delimitedText = UTType(declared: "public.delimited-values-text")
    public static let tabSeparatedText = UTType(declared: "public.tab-separated-values-text")
    public static let sourceCode = UTType(declared: "public.source-code")
    public static let swiftSource = UTType(declared: "public.swift-source")
    public static let javaScript = UTType(declared: "com.netscape.javascript-source")
    public static let propertyList = UTType(declared: "com.apple.property-list")
    public static let yaml = UTType(declared: "public.yaml")
    public static let log = UTType(declared: "public.log")
    public static let gif = UTType(declared: "com.compuserve.gif")
    public static let heic = UTType(declared: "public.heic")
    public static let tiff = UTType(declared: "public.tiff")
    public static let bmp = UTType(declared: "com.microsoft.bmp")
    public static let svg = UTType(declared: "public.svg-image")
    public static let webP = UTType(declared: "org.webmproject.webp")
    public static let audiovisualContent = UTType(declared: "public.audiovisual-content")
    public static let movie = UTType(declared: "public.movie")
    public static let video = UTType(declared: "public.video")
    public static let mpeg4Movie = UTType(declared: "public.mpeg-4")
    public static let quickTimeMovie = UTType(declared: "com.apple.quicktime-movie")
    public static let audio = UTType(declared: "public.audio")
    public static let mp3 = UTType(declared: "public.mp3")
    public static let mpeg4Audio = UTType(declared: "public.mpeg-4-audio")
    public static let wav = UTType(declared: "com.microsoft.waveform-audio")
    public static let archive = UTType(declared: "public.archive")
    public static let zip = UTType(declared: "public.zip-archive")
    public static let gzip = UTType(declared: "org.gnu.gnu-zip-archive")
    public static let vCard = UTType(declared: "public.vcard")
    public static let emailMessage = UTType(declared: "public.email-message")
    public static let spreadsheet = UTType(declared: "public.spreadsheet")
    public static let presentation = UTType(declared: "public.presentation")
    public static let epub = UTType(declared: "org.idpf.epub-container")
    public static let font = UTType(declared: "public.font")

    // The rest of the system types (Apple's UTCoreTypes).
    public static let ahap = UTType(declared: "com.apple.haptics.ahap")
    public static let aiff = UTType(declared: "public.aiff-audio")
    public static let aliasFile = UTType(declared: "com.apple.alias-file")
    public static let appleArchive = UTType(declared: "com.apple.archive")
    public static let appleProtectedMPEG4Audio = UTType(declared: "com.apple.protected-mpeg-4-audio")
    public static let appleProtectedMPEG4Video = UTType(declared: "com.apple.protected-mpeg-4-video")
    public static let appleScript = UTType(declared: "com.apple.applescript.text")
    public static let application = UTType(declared: "com.apple.application")
    public static let applicationBundle = UTType(declared: "com.apple.application-bundle")
    public static let applicationExtension = UTType(declared: "com.apple.application-and-system-extension")
    public static let arReferenceObject = UTType(declared: "com.apple.arobject")
    public static let assemblyLanguageSource = UTType(declared: "public.assembly-source")
    public static let avi = UTType(declared: "public.avi")
    public static let binaryPropertyList = UTType(declared: "com.apple.binary-property-list")
    public static let bookmark = UTType(declared: "public.bookmark")
    public static let bundle = UTType(declared: "com.apple.bundle")
    public static let bz2 = UTType(declared: "public.bzip2-archive")
    public static let cHeader = UTType(declared: "public.c-header")
    public static let cPlusPlusHeader = UTType(declared: "public.c-plus-plus-header")
    public static let cPlusPlusSource = UTType(declared: "public.c-plus-plus-source")
    public static let cSource = UTType(declared: "public.c-source")
    public static let calendarEvent = UTType(declared: "public.calendar-event")
    public static let contact = UTType(declared: "public.contact")
    public static let css = UTType(declared: "public.css")
    public static let database = UTType(declared: "public.database")
    public static let diskImage = UTType(declared: "public.disk-image")
    public static let dng = UTType(declared: "com.adobe.raw-image")
    public static let exe = UTType(declared: "com.microsoft.windows-executable")
    public static let executable = UTType(declared: "public.executable")
    public static let exr = UTType(declared: "com.ilm.openexr-image")
    public static let flatRTFD = UTType(declared: "com.apple.flat-rtfd")
    public static let framework = UTType(declared: "com.apple.framework")
    public static let geoJSON = UTType(declared: "public.geojson")
    public static let heics = UTType(declared: "public.heics")
    public static let heif = UTType(declared: "public.heif")
    public static let icns = UTType(declared: "com.apple.icns")
    public static let ico = UTType(declared: "com.microsoft.ico")
    public static let internetLocation = UTType(declared: "com.apple.internet-location")
    public static let internetShortcut = UTType(declared: "com.microsoft.internet-shortcut")
    public static let jpegxl = UTType(declared: "public.jpeg-xl")
    public static let linkPresentationMetadata = UTType(declared: "com.apple.linkpresentation.metadata")
    public static let livePhoto = UTType(declared: "com.apple.live-photo")
    public static let m3uPlaylist = UTType(declared: "public.m3u-playlist")
    public static let makefile = UTType(declared: "public.make-source")
    public static let midi = UTType(declared: "public.midi-audio")
    public static let mountPoint = UTType(declared: "com.apple.mount-point")
    public static let mpeg = UTType(declared: "public.mpeg")
    public static let mpeg2TransportStream = UTType(declared: "public.mpeg-2-transport-stream")
    public static let mpeg2Video = UTType(declared: "public.mpeg-2-video")
    public static let objectiveCPlusPlusSource = UTType(declared: "public.objective-c-plus-plus-source")
    public static let objectiveCSource = UTType(declared: "public.objective-c-source")
    public static let osaScript = UTType(declared: "com.apple.applescript.script")
    public static let osaScriptBundle = UTType(declared: "com.apple.applescript.script-bundle")
    public static let `package` = UTType(declared: "com.apple.package")
    public static let perlScript = UTType(declared: "public.perl-script")
    public static let phpScript = UTType(declared: "public.php-script")
    public static let pkcs12 = UTType(declared: "com.rsa.pkcs-12")
    public static let playlist = UTType(declared: "public.playlist")
    public static let pluginBundle = UTType(declared: "com.apple.plugin")
    public static let pythonScript = UTType(declared: "public.python-script")
    public static let quickLookGenerator = UTType(declared: "com.apple.quicklook-generator")
    public static let rawImage = UTType(declared: "public.camera-raw-image")
    public static let realityFile = UTType(declared: "com.apple.reality")
    public static let resolvable = UTType(declared: "com.apple.resolvable")
    public static let rtfd = UTType(declared: "com.apple.rtfd")
    public static let rubyScript = UTType(declared: "public.ruby-script")
    public static let sceneKitScene = UTType(declared: "com.apple.scenekit.scene")
    public static let script = UTType(declared: "public.script")
    public static let shellScript = UTType(declared: "public.shell-script")
    public static let spotlightImporter = UTType(declared: "com.apple.metadata-importer")
    public static let symbolicLink = UTType(declared: "public.symlink")
    public static let systemPreferencesPane = UTType(declared: "com.apple.systempreference.prefpane")
    public static let tarArchive = UTType(declared: "public.tar-archive")
    public static let threeDContent = UTType(declared: "public.3d-content")
    public static let toDoItem = UTType(declared: "public.to-do-item")
    public static let unixExecutable = UTType(declared: "public.unix-executable")
    public static let urlBookmarkData = UTType(declared: "com.apple.bookmark")
    public static let usd = UTType(declared: "com.pixar.universal-scene-description")
    public static let usdz = UTType(declared: "com.pixar.universal-scene-description-mobile")
    public static let utf16ExternalPlainText = UTType(declared: "public.utf16-external-plain-text")
    public static let utf8TabSeparatedText = UTType(declared: "public.utf8-tab-separated-values-text")
    public static let volume = UTType(declared: "public.volume")
    public static let webArchive = UTType(declared: "com.apple.webarchive")
    public static let x509Certificate = UTType(declared: "public.x509-certificate")
    public static let xmlPropertyList = UTType(declared: "com.apple.xml-property-list")
    public static let xpcService = UTType(declared: "com.apple.xpc-service")

    /// The identifier, as Apple's description gives it.
    public var description: String { identifier }
    /// Whether the system declares the type: the `public.` and `com.apple.` ones.
    public var isPublic: Bool { identifier.hasPrefix("public.") }
    public var isDeclared: Bool { !isDynamic }
    public var isDynamic: Bool { identifier.hasPrefix("dyn.") }

    /// The type for a filename extension. One that nobody declares gets a dynamic type, which only this extension names.
    public init?(filenameExtension: String) {
        self.identifier = TypeTable.identifier(forFilenameExtension: filenameExtension) ?? TypeTable.dynamic(filenameExtension)
    }

    /// Every filename extension that names the type, its preferred one first: the list its
    /// `tags[.filenameExtension]` gives, so a filter built from the list takes each file
    /// `init(filenameExtension:)` recognizes as the type.
    private var filenameExtensionTags: [String] {
        guard let preferred = preferredFilenameExtension else { return [] }
        var tags = [preferred]
        for alias in TypeTable.extensionAliases where alias.identifier == identifier && alias.extension != preferred {
            tags.append(alias.extension)
        }
        return tags
    }

    /// The file extension for the common types (a download's name, the open panel's filter,
    /// `URL.appendingPathComponent(_:conformingTo:)`): each declared type's preferred tag in
    /// Apple's system type table, nil for the abstract ones (data, image, movie, archive…).
    public var preferredFilenameExtension: String? {
        if let known = TypeTable.preferredExtensions[identifier] ?? TypeTable.dynamicExtension(of: identifier) { return known }
        // An exported type's identifier ends with its extension by convention ("com.example.notes").
        guard !identifier.hasPrefix("public."), !identifier.hasPrefix("com.apple."), !identifier.hasPrefix("dyn.") else { return nil }
        return identifier.split(separator: ".").last.map(String.init)
    }


    /// Whether a URL of the type names a directory: folders, packages, bundles and volumes.
    fileprivate var isDirectoryType: Bool {
        switch identifier {
        case "public.directory", "public.folder", "public.volume", "com.apple.package", "com.apple.bundle", "com.apple.application-bundle": return true
        default: return false
        }
    }
}

/// A kind of tag a type carries: a filename extension or a MIME type (Apple's `UTTagClass`).
public struct UTTagClass: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let filenameExtension = UTTagClass(rawValue: "public.filename-extension")
    public static let mimeType = UTTagClass(rawValue: "public.mime-type")
    public var description: String { rawValue }
    public var debugDescription: String { "UTTagClass(\(rawValue))" }
}

extension UTType: Codable, CustomDebugStringConvertible {
    /// Coded as its identifier, so a saved document type reads back as the same type.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let identifier = try container.decode(String.self)
        guard !identifier.isEmpty else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "An empty type identifier")
        }
        self.init(declared: identifier)
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(identifier)
    }

    public var debugDescription: String { "<\(identifier)>" }

    /// The type's name as the Files app shows it ("PNG Image"); an app's own type reads as its
    /// identifier, since its Info.plist's description isn't read here.
    public var localizedDescription: String? { Self.descriptions[identifier] ?? (isDynamic ? nil : identifier) }

    /// The page that documents the type (an app's Info.plist entry); none is declared here.
    public var referenceURL: URL? { nil }
    /// The declaration's version (an app's Info.plist entry); none is declared here.
    public var version: NSNumber? { nil }

    private static let descriptions: [String: String] = [
        "public.item": "Item", "public.data": "Data", "public.content": "Content", "public.text": "Text",
        "public.plain-text": "Plain Text", "public.utf8-plain-text": "Plain Text", "public.utf16-plain-text": "Plain Text",
        "public.url": "URL", "public.file-url": "File URL", "public.json": "JSON", "public.image": "Image",
        "public.png": "PNG Image", "public.jpeg": "JPEG Image", "com.adobe.pdf": "PDF Document", "public.html": "HTML Text",
        "public.rtf": "Rich Text Document", "public.xml": "XML Text", "public.comma-separated-values-text": "Comma-Separated Text",
        "public.tab-separated-values-text": "Tab-Separated Text", "public.swift-source": "Swift Source",
        "com.netscape.javascript-source": "JavaScript Source", "com.apple.property-list": "Property List", "public.yaml": "YAML",
        "public.log": "Log File", "com.compuserve.gif": "GIF Image", "public.heic": "HEIC Image", "public.tiff": "TIFF Image",
        "com.microsoft.bmp": "BMP Image", "public.svg-image": "SVG Image", "org.webmproject.webp": "WebP Image",
        "public.movie": "Movie", "public.video": "Video", "public.audio": "Audio", "public.audiovisual-content": "Audiovisual Content",
        "public.mpeg-4": "MPEG-4 Movie", "com.apple.quicktime-movie": "QuickTime Movie", "public.mp3": "MP3 Audio",
        "public.mpeg-4-audio": "MPEG-4 Audio", "com.apple.m4a-audio": "Apple MPEG-4 Audio", "net.daringfireball.markdown": "Markdown Document", "com.microsoft.waveform-audio": "Waveform Audio", "public.archive": "Archive",
        "public.zip-archive": "ZIP Archive", "org.gnu.gnu-zip-archive": "Gzip Archive", "public.vcard": "vCard",
        "public.email-message": "Email Message", "org.idpf.epub-container": "EPUB Document", "public.folder": "Folder",
        "public.directory": "Directory", "public.font": "Font", "public.source-code": "Source Code", "public.presentation": "Presentation",
        "public.spreadsheet": "Spreadsheet", "public.composite-content": "Composite Content", "public.message": "Message",
        "com.apple.haptics.ahap": "Haptic Pattern",
        "public.aiff-audio": "AIFF Audio",
        "com.apple.alias-file": "Alias",
        "com.apple.archive": "Apple Archive",
        "com.apple.protected-mpeg-4-audio": "Protected MPEG-4 Audio",
        "com.apple.protected-mpeg-4-video": "Protected MPEG-4 Video",
        "com.apple.applescript.text": "AppleScript",
        "com.apple.application": "Application",
        "com.apple.application-bundle": "Application",
        "com.apple.application-and-system-extension": "App Extension",
        "com.apple.arobject": "AR Reference Object",
        "public.assembly-source": "Assembly Source",
        "public.avi": "AVI Movie",
        "com.apple.binary-property-list": "Binary Property List",
        "public.bookmark": "Bookmark",
        "com.apple.bundle": "Bundle",
        "public.bzip2-archive": "Bzip2 Archive",
        "public.c-header": "C Header",
        "public.c-plus-plus-header": "C++ Header",
        "public.c-plus-plus-source": "C++ Source",
        "public.c-source": "C Source",
        "public.calendar-event": "Calendar Event",
        "public.contact": "Contact",
        "public.css": "CSS Style Sheet",
        "public.database": "Database",
        "public.disk-image": "Disk Image",
        "com.adobe.raw-image": "DNG Image",
        "com.microsoft.windows-executable": "Windows Executable",
        "public.executable": "Executable",
        "com.ilm.openexr-image": "OpenEXR Image",
        "com.apple.flat-rtfd": "Flat RTFD",
        "com.apple.framework": "Framework",
        "public.geojson": "GeoJSON",
        "public.heics": "HEIC Image Sequence",
        "public.heif": "HEIF Image",
        "com.apple.icns": "Apple Icon Image",
        "com.microsoft.ico": "Windows Icon Image",
        "com.apple.internet-location": "Internet Location",
        "com.microsoft.internet-shortcut": "Internet Shortcut",
        "public.jpeg-xl": "JPEG XL Image",
        "com.apple.linkpresentation.metadata": "Link Metadata",
        "com.apple.live-photo": "Live Photo",
        "public.m3u-playlist": "M3U Playlist",
        "public.make-source": "Makefile",
        "public.midi-audio": "MIDI Audio",
        "com.apple.mount-point": "Mount Point",
        "public.mpeg": "MPEG Movie",
        "public.mpeg-2-transport-stream": "MPEG-2 Transport Stream",
        "public.mpeg-2-video": "MPEG-2 Video",
        "public.objective-c-plus-plus-source": "Objective-C++ Source",
        "public.objective-c-source": "Objective-C Source",
        "com.apple.applescript.script": "Compiled Script",
        "com.apple.applescript.script-bundle": "Script Bundle",
        "com.apple.package": "Package",
        "public.perl-script": "Perl Script",
        "public.php-script": "PHP Script",
        "com.rsa.pkcs-12": "Personal Information Exchange",
        "public.playlist": "Playlist",
        "com.apple.plugin": "Plug-in",
        "public.python-script": "Python Script",
        "com.apple.quicklook-generator": "Quick Look Generator",
        "public.camera-raw-image": "Camera Raw Image",
        "com.apple.reality": "Reality File",
        "com.apple.resolvable": "Resolvable",
        "com.apple.rtfd": "RTFD Document",
        "public.ruby-script": "Ruby Script",
        "com.apple.scenekit.scene": "SceneKit Scene",
        "public.script": "Script",
        "public.shell-script": "Shell Script",
        "com.apple.metadata-importer": "Spotlight Importer",
        "public.symlink": "Symbolic Link",
        "com.apple.systempreference.prefpane": "Settings Pane",
        "public.tar-archive": "Tar Archive",
        "public.3d-content": "3D Content",
        "public.to-do-item": "To-Do Item",
        "public.unix-executable": "Unix Executable",
        "com.apple.bookmark": "URL Bookmark Data",
        "com.pixar.universal-scene-description": "Universal Scene Description",
        "com.pixar.universal-scene-description-mobile": "USDZ Model",
        "public.utf16-external-plain-text": "UTF-16 Text",
        "public.utf8-tab-separated-values-text": "UTF-8 Tab-Separated Text",
        "public.volume": "Volume",
        "com.apple.webarchive": "Web Archive",
        "public.x509-certificate": "Certificate",
        "com.apple.xml-property-list": "XML Property List",
        "com.apple.xpc-service": "XPC Service",
    ]
}

/// The URL methods UniformTypeIdentifiers adds.
extension URL {
    /// The URL with a path component added, given the type's filename extension unless the name
    /// already has one of that type; a directory type adds it as a directory.
    public func appendingPathComponent(_ partialName: String, conformingTo contentType: UTType) -> URL {
        if contentType.isDirectoryType { return appendingPathComponent(partialName, isDirectory: true) }
        return appendingPathComponent(partialName).appendingPathExtension(for: contentType)
    }

    public mutating func appendPathComponent(_ partialName: String, conformingTo contentType: UTType) {
        self = appendingPathComponent(partialName, conformingTo: contentType)
    }

    /// The URL with the type's filename extension added, unless it already has one of that type.
    public func appendingPathExtension(for contentType: UTType) -> URL {
        guard let wanted = contentType.preferredFilenameExtension else { return self }
        let current = pathExtension.lowercased()
        if !current.isEmpty, current == wanted || UTType(filenameExtension: current) == contentType { return self }
        return appendingPathExtension(wanted)
    }

    public mutating func appendPathExtension(for contentType: UTType) {
        self = appendingPathExtension(for: contentType)
    }
}

extension UTType {
    /// The MIME type that names it, or the identifier itself for the rest.
    fileprivate var mime: String {
        switch identifier {
        case "public.plain-text", "public.text": return "text/plain"
        case "public.utf8-plain-text": return "text/plain"
        case "public.url", "public.file-url": return "text/uri-list"
        case "public.html": return "text/html"
        case "public.json": return "application/json"
        case "public.png": return "image/png"
        case "public.jpeg": return "image/jpeg"
        case "public.rtf": return "text/rtf"
        case "public.xml": return "application/xml"
        case "public.comma-separated-values-text": return "text/csv"
        case "public.data", "public.item", "public.content": return "application/octet-stream"
        default: return identifier
        }
    }

    /// The type for a MIME type (or an identifier).
    fileprivate init(mime: String) {
        let lower = mime.lowercased()
        let identifier: String
        switch lower.split(separator: ";").first.map(String.init) ?? lower {
        case "text/plain": identifier = "public.plain-text"
        case "text": identifier = "public.utf8-plain-text"
        case "text/uri-list", "url": identifier = "public.url"
        case "text/html": identifier = "public.html"
        case "application/json": identifier = "public.json"
        case "image/png": identifier = "public.png"
        case "image/jpeg", "image/jpg": identifier = "public.jpeg"
        case "text/rtf", "application/rtf": identifier = "public.rtf"
        case "application/xml", "text/xml": identifier = "public.xml"
        case "text/csv": identifier = "public.comma-separated-values-text"
        case "application/octet-stream", "files": identifier = "public.data"
        default: identifier = mime
        }
        self.init(declared: identifier)
    }

    /// Whether the type is text.
    private var isText: Bool { identifier.hasPrefix("public.") && identifier.contains("text") || ["public.json", "public.html", "public.xml"].contains(identifier) }

    /// Whether the type conforms to another: itself, its parents' chain (PNG to image, Swift
    /// source to source code to plain text to text, MPEG-4 to movie to audiovisual content),
    /// the text types (but URLs) to `text`, and everything to `data`, `item` and `content`.
    public func conforms(to other: UTType) -> Bool {
        if self == other { return true }
        if other == .item { return true }
        if other == .data || other == .content { return !isDirectory }
        if other == .plainText && self == .utf8PlainText { return true }
        if other == .text && isText && self != .url && self != .fileURL { return true }
        return ancestors.contains(other.identifier)
    }

    /// A folder is an item without data of its own.
    private var isDirectory: Bool { identifier == "public.directory" || ancestors.contains("public.directory") }

    /// Every identifier up the type's parents, following both a type's parent and, for the few
    /// types with more than one (an app bundle is a bundle and an application), the others.
    private var ancestors: Set<String> {
        var found: Set<String> = []
        var pending = [identifier]
        while let current = pending.popLast() {
            let above = (Self.parents[current].map { [$0] } ?? []) + (Self.otherParents[current] ?? [])
            for parent in above where found.insert(parent).inserted { pending.append(parent) }
        }
        return found
    }

    /// The further parents of the types with more than one.
    private static let otherParents: [String: [String]] = [
        "com.apple.application-bundle": ["com.apple.bundle", "com.apple.package"],
        "com.apple.rtfd": ["public.composite-content"],
    ]

    /// Whether the type is a subtype of another (conforms to it and is not it).
    public func isSubtype(of type: UTType) -> Bool { self != type && conforms(to: type) }
    /// Whether another type is a subtype of this one.
    public func isSupertype(of type: UTType) -> Bool { type.isSubtype(of: self) }

    /// The types this one conforms to, through its parents.
    public var supertypes: Set<UTType> {
        var found: Set<UTType> = isDirectory ? [.item] : [.data, .item, .content]
        for parent in ancestors { found.insert(UTType(declared: parent)) }
        if isText && self != .url && self != .fileURL { found.insert(.text) }
        found.remove(self)
        return found
    }

    /// Each type's parent, for the common types.
    private static let parents: [String: String] = [
        "public.utf8-plain-text": "public.plain-text", "public.utf16-plain-text": "public.plain-text",
        "public.plain-text": "public.text", "public.html": "public.text", "public.xml": "public.text",
        "public.json": "public.text", "public.rtf": "public.text", "public.yaml": "public.text", "public.log": "public.text",
        "public.comma-separated-values-text": "public.delimited-values-text", "public.tab-separated-values-text": "public.delimited-values-text",
        "public.delimited-values-text": "public.text", "public.source-code": "public.plain-text",
        "public.swift-source": "public.source-code", "com.netscape.javascript-source": "public.source-code",
        "public.png": "public.image", "public.jpeg": "public.image", "com.compuserve.gif": "public.image",
        "public.heic": "public.image", "public.tiff": "public.image", "com.microsoft.bmp": "public.image",
        "public.svg-image": "public.image", "org.webmproject.webp": "public.image",
        "public.movie": "public.audiovisual-content", "public.video": "public.movie",
        "public.mpeg-4": "public.movie", "com.apple.quicktime-movie": "public.movie",
        "public.audio": "public.audiovisual-content", "public.mp3": "public.audio",
        "public.mpeg-4-audio": "public.audio", "com.apple.m4a-audio": "public.mpeg-4-audio", "net.daringfireball.markdown": "public.plain-text", "com.microsoft.waveform-audio": "public.audio",
        "com.adobe.pdf": "public.composite-content", "org.idpf.epub-container": "public.composite-content",
        "public.zip-archive": "public.archive", "org.gnu.gnu-zip-archive": "public.archive",
        "public.folder": "public.directory", "public.file-url": "public.url",
        "com.apple.haptics.ahap": "public.json", "public.aiff-audio": "public.audio", "com.apple.alias-file": "com.apple.resolvable", "com.apple.archive": "public.archive", "com.apple.protected-mpeg-4-audio": "public.audio", "com.apple.protected-mpeg-4-video": "public.movie", "com.apple.applescript.text": "public.script", "com.apple.application": "public.executable", "com.apple.application-bundle": "com.apple.application", "com.apple.application-and-system-extension": "com.apple.bundle", "public.assembly-source": "public.source-code", "public.avi": "public.movie", "com.apple.binary-property-list": "com.apple.property-list", "com.apple.bundle": "public.directory", "public.bzip2-archive": "public.archive", "public.c-header": "public.source-code", "public.c-plus-plus-header": "public.source-code", "public.c-plus-plus-source": "public.source-code", "public.c-source": "public.source-code", "public.css": "public.text", "public.disk-image": "public.archive", "com.adobe.raw-image": "public.camera-raw-image", "com.microsoft.windows-executable": "public.executable", "com.ilm.openexr-image": "public.image", "com.apple.framework": "com.apple.bundle", "public.geojson": "public.json", "public.heics": "public.image", "public.heif": "public.image", "com.apple.icns": "public.image", "com.microsoft.ico": "public.image", "public.jpeg-xl": "public.image", "public.m3u-playlist": "public.playlist", "public.make-source": "public.source-code", "public.midi-audio": "public.audio", "com.apple.mount-point": "public.folder", "public.mpeg": "public.movie", "public.mpeg-2-transport-stream": "public.movie", "public.mpeg-2-video": "public.movie", "public.objective-c-plus-plus-source": "public.source-code", "public.objective-c-source": "public.source-code", "com.apple.applescript.script": "public.script", "com.apple.applescript.script-bundle": "com.apple.bundle", "com.apple.package": "public.directory", "public.perl-script": "public.script", "public.php-script": "public.script", "com.apple.plugin": "com.apple.bundle", "public.python-script": "public.script", "com.apple.quicklook-generator": "com.apple.bundle", "public.camera-raw-image": "public.image", "com.apple.rtfd": "com.apple.package", "public.ruby-script": "public.script", "public.script": "public.source-code", "public.shell-script": "public.script", "com.apple.metadata-importer": "com.apple.bundle", "public.symlink": "com.apple.resolvable", "com.apple.systempreference.prefpane": "com.apple.bundle", "public.tar-archive": "public.archive", "public.unix-executable": "public.executable", "com.pixar.universal-scene-description": "public.3d-content", "com.pixar.universal-scene-description-mobile": "public.3d-content", "public.utf16-external-plain-text": "public.plain-text", "public.utf8-tab-separated-values-text": "public.tab-separated-values-text", "public.volume": "public.folder", "com.apple.xml-property-list": "com.apple.property-list", "com.apple.xpc-service": "com.apple.bundle",
    ]

    /// The MIME type a browser or a server names the type with; nil when none is known.
    public var preferredMIMEType: String? {
        switch identifier {
        case "public.data", "public.item", "public.content": return nil
        case "com.compuserve.gif": return "image/gif"
        case "public.heic": return "image/heic"
        case "public.tiff": return "image/tiff"
        case "com.microsoft.bmp": return "image/bmp"
        case "public.svg-image": return "image/svg+xml"
        case "org.webmproject.webp": return "image/webp"
        case "public.mpeg-4": return "video/mp4"
        case "com.apple.quicktime-movie": return "video/quicktime"
        case "public.mp3": return "audio/mpeg"
        case "public.mpeg-4-audio": return "audio/mp4"
        case "com.apple.m4a-audio": return "audio/x-m4a"
        case "net.daringfireball.markdown": return "text/markdown"
        case "com.microsoft.waveform-audio": return "audio/vnd.wave"
        case "public.zip-archive": return "application/zip"
        case "org.gnu.gnu-zip-archive": return "application/gzip"
        case "com.adobe.pdf": return "application/pdf"
        case "public.vcard": return "text/vcard"
        case "public.yaml": return "application/x-yaml"
        case "com.netscape.javascript-source": return "text/javascript"
        case "public.tab-separated-values-text": return "text/tab-separated-values"
        case "org.idpf.epub-container": return "application/epub+zip"
        case "public.aiff-audio": return "audio/aiff"
        case "public.avi": return "video/avi"
        case "public.bzip2-archive": return "application/x-bzip2"
        case "public.calendar-event": return "text/calendar"
        case "public.css": return "text/css"
        case "com.adobe.raw-image": return "image/x-adobe-dng"
        case "com.ilm.openexr-image": return "image/x-exr"
        case "public.geojson": return "application/geo+json"
        case "public.heics": return "image/heic-sequence"
        case "public.heif": return "image/heif"
        case "com.microsoft.ico": return "image/vnd.microsoft.icon"
        case "public.jpeg-xl": return "image/jxl"
        case "public.m3u-playlist": return "audio/mpegurl"
        case "public.midi-audio": return "audio/midi"
        case "public.mpeg": return "video/mpeg"
        case "public.mpeg-2-transport-stream": return "video/mp2t"
        case "public.perl-script": return "text/x-perl-script"
        case "public.php-script": return "text/php"
        case "com.rsa.pkcs-12": return "application/x-pkcs12"
        case "public.python-script": return "text/x-python-script"
        case "public.ruby-script": return "text/x-ruby-script"
        case "public.shell-script": return "application/x-sh"
        case "public.tar-archive": return "application/x-tar"
        case "com.pixar.universal-scene-description-mobile": return "model/vnd.usdz+zip"
        case "com.apple.webarchive": return "application/x-webarchive"
        case "public.x509-certificate": return "application/x-x509-ca-cert"
        default:
            return mime == identifier ? nil : mime
        }
    }

    /// The type a MIME type names, where one is known.
    public init?(mimeType: String, conformingTo supertype: UTType = .data) {
        let lower = String((mimeType.lowercased().split(separator: ";").first ?? "").filter { $0 != " " })
        let extra: [String: String] = [
            "image/gif": "com.compuserve.gif", "image/heic": "public.heic", "image/tiff": "public.tiff", "image/bmp": "com.microsoft.bmp",
            "image/svg+xml": "public.svg-image", "image/webp": "org.webmproject.webp", "video/mp4": "public.mpeg-4",
            "video/quicktime": "com.apple.quicktime-movie", "audio/mpeg": "public.mp3", "audio/mp4": "public.mpeg-4-audio",
            "audio/wav": "com.microsoft.waveform-audio", "audio/vnd.wave": "com.microsoft.waveform-audio", "audio/x-m4a": "com.apple.m4a-audio",
            "text/markdown": "net.daringfireball.markdown", "application/zip": "public.zip-archive", "application/gzip": "org.gnu.gnu-zip-archive",
            "application/pdf": "com.adobe.pdf", "text/vcard": "public.vcard", "text/javascript": "com.netscape.javascript-source",
            "text/tab-separated-values": "public.tab-separated-values-text", "application/epub+zip": "org.idpf.epub-container",
            "audio/aiff": "public.aiff-audio", "video/avi": "public.avi", "application/x-bzip2": "public.bzip2-archive", "text/calendar": "public.calendar-event", "text/css": "public.css", "image/x-adobe-dng": "com.adobe.raw-image", "image/x-exr": "com.ilm.openexr-image", "application/geo+json": "public.geojson", "image/heic-sequence": "public.heics", "image/heif": "public.heif", "image/vnd.microsoft.icon": "com.microsoft.ico", "image/jxl": "public.jpeg-xl", "audio/mpegurl": "public.m3u-playlist", "audio/midi": "public.midi-audio", "video/mpeg": "public.mpeg", "video/mp2t": "public.mpeg-2-transport-stream", "text/x-perl-script": "public.perl-script", "text/php": "public.php-script", "application/x-pkcs12": "com.rsa.pkcs-12", "text/x-python-script": "public.python-script", "text/x-ruby-script": "public.ruby-script", "application/x-sh": "public.shell-script", "application/x-tar": "public.tar-archive", "model/vnd.usdz+zip": "com.pixar.universal-scene-description-mobile", "application/x-webarchive": "com.apple.webarchive", "application/x-x509-ca-cert": "public.x509-certificate",
        ]
        if let identifier = extra[lower] {
            self = UTType(declared: identifier)
        } else {
            let type = UTType(mime: lower)
            guard type.identifier != lower, type != .data else { return nil }
            self = type
        }
        guard conforms(to: supertype) else { return nil }
    }

    /// The type for a filename extension that conforms to the given type, or a dynamic type if none does.
    public init?(filenameExtension: String, conformingTo supertype: UTType) {
        guard let type = UTType(filenameExtension: filenameExtension) else { return nil }
        self = type.conforms(to: supertype) ? type : UTType(declared: TypeTable.dynamic(filenameExtension))
    }

    /// The type's tags: the filename extensions that name it (the preferred one first) and its
    /// MIME type, where it has them.
    public var tags: [UTTagClass: [String]] {
        var tags: [UTTagClass: [String]] = [:]
        let extensions = filenameExtensionTags
        if !extensions.isEmpty { tags[.filenameExtension] = extensions }
        if let mime = preferredMIMEType { tags[.mimeType] = [mime] }
        return tags
    }

    /// The type a tag names (a filename extension or a MIME type), conforming to the given type.
    /// Apple's makes a dynamic type for a tag nobody declares; here that is nil, as it is for a
    /// tag class other than those two.
    public init?(tag: String, tagClass: UTTagClass, conformingTo supertype: UTType?) {
        let found: UTType?
        switch tagClass {
        case .filenameExtension: found = UTType(filenameExtension: tag)
        case .mimeType: found = UTType(mimeType: tag)
        default: found = nil
        }
        guard let type = found, supertype.map(type.conforms(to:)) ?? true else { return nil }
        self = type
    }

    /// The types a tag names that conform to the given type: the one known here, or none.
    public static func types(tag: String, tagClass: UTTagClass, conformingTo supertype: UTType?) -> [UTType] {
        UTType(tag: tag, tagClass: tagClass, conformingTo: supertype).map { [$0] } ?? []
    }
}

/// Apple's system type table as far as filename extensions go: each declared type's preferred
/// extension and the other extensions that name a type.
enum TypeTable {
    /// Each declared type's preferred filename extension (the system type table's first tag).
    static let preferredExtensions: [String: String] = [
        "public.plain-text": "txt", "public.utf8-plain-text": "txt", "public.utf16-plain-text": "txt", "public.text": "txt",
        "public.json": "json", "public.png": "png", "public.jpeg": "jpeg", "com.adobe.pdf": "pdf", "public.rtf": "rtf",
        "public.html": "html", "public.xml": "xml", "public.comma-separated-values-text": "csv",
        "public.tab-separated-values-text": "tsv", "public.swift-source": "swift", "com.netscape.javascript-source": "js",
        "com.apple.property-list": "plist", "public.yaml": "yaml", "public.log": "log", "com.compuserve.gif": "gif",
        "public.heic": "heic", "public.tiff": "tiff", "com.microsoft.bmp": "bmp", "public.svg-image": "svg",
        "org.webmproject.webp": "webp", "public.mpeg-4": "mp4", "com.apple.quicktime-movie": "mov", "public.mp3": "mp3",
        "public.mpeg-4-audio": "m4a", "com.apple.m4a-audio": "m4a", "net.daringfireball.markdown": "md", "com.microsoft.waveform-audio": "wav", "public.zip-archive": "zip",
        "org.gnu.gnu-zip-archive": "gz", "public.vcard": "vcf", "public.email-message": "eml", "org.idpf.epub-container": "epub",
        "com.apple.haptics.ahap": "ahap", "public.aiff-audio": "aiff", "com.apple.archive": "aar", "com.apple.protected-mpeg-4-audio": "m4p", "com.apple.applescript.text": "applescript", "com.apple.application-bundle": "app", "com.apple.application-and-system-extension": "appex", "com.apple.arobject": "arobject", "public.assembly-source": "s", "public.avi": "avi", "public.bzip2-archive": "bz2", "public.c-header": "h", "public.c-plus-plus-header": "hpp", "public.c-plus-plus-source": "cpp", "public.c-source": "c", "public.calendar-event": "ics", "public.css": "css", "com.adobe.raw-image": "dng", "com.microsoft.windows-executable": "exe", "com.ilm.openexr-image": "exr", "com.apple.framework": "framework", "public.geojson": "geojson", "public.heics": "heics", "public.heif": "heif", "com.apple.icns": "icns", "com.microsoft.ico": "ico", "com.apple.internet-location": "webloc", "com.microsoft.internet-shortcut": "url", "public.jpeg-xl": "jxl", "public.m3u-playlist": "m3u", "public.midi-audio": "mid", "public.mpeg": "mpg", "public.mpeg-2-transport-stream": "ts", "public.mpeg-2-video": "m2v", "public.objective-c-plus-plus-source": "mm", "public.objective-c-source": "m", "com.apple.applescript.script": "scpt", "com.apple.applescript.script-bundle": "scptd", "public.perl-script": "pl", "public.php-script": "php", "com.rsa.pkcs-12": "p12", "com.apple.plugin": "plugin", "public.python-script": "py", "com.apple.quicklook-generator": "qlgenerator", "com.apple.reality": "reality", "public.ruby-script": "rb", "com.apple.scenekit.scene": "scn", "public.shell-script": "sh", "com.apple.metadata-importer": "mdimporter", "com.apple.systempreference.prefpane": "prefPane", "public.tar-archive": "tar", "com.pixar.universal-scene-description": "usd", "com.pixar.universal-scene-description-mobile": "usdz", "com.apple.webarchive": "webarchive", "public.x509-certificate": "cer", "com.apple.xpc-service": "xpc",
    ]

    /// The extensions besides each type's preferred one that name it, in the order the type's tag
    /// list gives them after the preferred one.
    static let extensionAliases: [(extension: String, identifier: String)] = [
        ("txt", "public.plain-text"), ("text", "public.plain-text"), ("jpg", "public.jpeg"), ("jpe", "public.jpeg"),
        ("htm", "public.html"), ("tif", "public.tiff"), ("yml", "public.yaml"), ("m4v", "public.mpeg-4"),
        ("qt", "com.apple.quicktime-movie"), ("wave", "com.microsoft.waveform-audio"),
        ("m4a", "com.apple.m4a-audio"), ("markdown", "net.daringfireball.markdown"),
    ]

    /// The identifier of the type a filename extension names, where one is known here.
    static func identifier(forFilenameExtension filenameExtension: String) -> String? {
        let lower = filenameExtension.lowercased()
        return extensionAliases.first(where: { $0.extension == lower })?.identifier
            ?? preferredExtensions.first(where: { $0.value == lower })?.key
    }

    private static let digits = Array("abcdefghkmnpqrstuvwxyz0123456789".utf8)

    /// The identifier of a type that only a filename extension names. It holds the extension, five bits to a letter.
    static func dynamic(_ filenameExtension: String) -> String {
        var (letters, bits, count): ([UInt8], Int, Int) = ([], 0, 0)
        for byte in filenameExtension.lowercased().utf8 {
            (bits, count) = (bits << 8 | Int(byte), count + 8)
            while count >= 5 {
                count -= 5
                letters.append(digits[bits >> count & 31])
            }
            bits &= 1 << count - 1
        }
        if count > 0 { letters.append(digits[bits << (5 - count) & 31]) }
        return "dyn.a" + String(decoding: letters, as: UTF8.self)
    }
    static func dynamicExtension(of identifier: String) -> String? {
        guard identifier.hasPrefix("dyn.a") else { return nil }
        var (bytes, bits, count): ([UInt8], Int, Int) = ([], 0, 0)
        for letter in identifier.utf8.dropFirst(5) {
            guard let digit = digits.firstIndex(of: letter) else { return nil }
            (bits, count) = (bits << 5 | digit, count + 5)
            if count >= 8 {
                count -= 8
                bytes.append(UInt8(bits >> count & 255))
            }
            bits &= 1 << count - 1
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
