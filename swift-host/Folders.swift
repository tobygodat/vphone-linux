import FoundationEssentials

extension URL {
    public static var documentsDirectory: URL { folder(.documentDirectory) }
    public static var libraryDirectory: URL { folder(.libraryDirectory) }
    public static var cachesDirectory: URL { folder(.cachesDirectory) }
    public static var applicationSupportDirectory: URL { folder(.applicationSupportDirectory) }

    private static func folder(_ kind: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: kind, in: .userDomainMask).first ?? homeDirectory
    }
}
