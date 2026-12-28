import Foundation

// Linux has no toll-free bridging, so Core Foundation's types are what Foundation has. ImageIO and Security say the same.
public typealias CFString = String
public typealias CFData = Data
public typealias CFMutableData = NSMutableData
public typealias CFURL = URL
public typealias CFArray = [Any]
public typealias CFDictionary = [AnyHashable: Any]
public typealias CFTypeRef = AnyObject
public typealias CFError = NSError
public typealias CFIndex = Int
public typealias CFTypeID = UInt
public typealias OSStatus = Int32

public let noErr: OSStatus = 0
public let kCFBooleanTrue: Bool! = true
public let kCFBooleanFalse: Bool! = false
public let kCFNull: NSNull! = NSNull()

/// Memory comes from the same place whatever the allocator.
public final class CFAllocator: Sendable {}
public let kCFAllocatorDefault: CFAllocator! = nil

public func CFBooleanGetTypeID() -> CFTypeID { 21 }
public func CFNumberGetTypeID() -> CFTypeID { 22 }
public func CFStringGetTypeID() -> CFTypeID { 7 }
public func CFNullGetTypeID() -> CFTypeID { 16 }
public func CFDictionaryGetTypeID() -> CFTypeID { 18 }
public func CFArrayGetTypeID() -> CFTypeID { 19 }
public func CFDataGetTypeID() -> CFTypeID { 20 }
public func CFDateGetTypeID() -> CFTypeID { 42 }
/// 0 for an object of another kind. A number made from a `Bool` is a boolean, as on Apple.
public func CFGetTypeID(_ value: CFTypeRef?) -> CFTypeID {
    switch value {
    case let number as NSNumber: type(of: number) == type(of: NSNumber(value: true)) ? CFBooleanGetTypeID() : CFNumberGetTypeID()
    case is NSString: CFStringGetTypeID()
    case is NSNull: CFNullGetTypeID()
    case is NSDictionary: CFDictionaryGetTypeID()
    case is NSArray: CFArrayGetTypeID()
    case is NSData: CFDataGetTypeID()
    case is NSDate: CFDateGetTypeID()
    default: 0
    }
}

/// Linux has no pools, because it has no Objective-C objects that wait in one.
public func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }

public typealias CFStringEncoding = UInt32
public let kCFStringEncodingInvalidId: CFStringEncoding = 0xffff_ffff
public enum CFStringBuiltInEncodings: CFStringEncoding, Sendable {
    case macRoman = 0, windowsLatin1 = 0x500, isoLatin1 = 0x201, nextStepLatin = 0xb01, ASCII = 0x600, unicode = 0x100
    case UTF8 = 0x0800_0100, nonLossyASCII = 0xbff, UTF16BE = 0x1000_0100, UTF16LE = 0x1400_0100
    case UTF32 = 0x0c00_0100, UTF32BE = 0x1800_0100, UTF32LE = 0x1c00_0100
}
public enum CFStringEncodings: Int, Sendable {
    case macJapanese = 1, macChineseTrad = 2, macKorean = 3
    case isoLatin2 = 0x202, isoLatinCyrillic = 0x205, isoLatinArabic = 0x206, isoLatinGreek = 0x207, isoLatinHebrew = 0x208, isoLatin5 = 0x209, isoLatin9 = 0x20f
    case windowsLatin2 = 0x501, windowsCyrillic = 0x502, windowsGreek = 0x503, windowsLatin5 = 0x504, windowsHebrew = 0x505, windowsArabic = 0x506
    case dosLatinUS = 0x400, dosLatin1 = 0x410, dosGreek = 0x405, dosLatin2 = 0x412, dosCyrillic = 0x413, dosTurkish = 0x414, dosHebrew = 0x417, dosArabic = 0x419, dosRussian = 0x41b, dosThai = 0x41d
    case dosJapanese = 0x420, dosChineseSimplif = 0x421, dosKorean = 0x422, dosChineseTrad = 0x423
    case GB_2312_80 = 0x630, GBK_95 = 0x631, GB_18030_2000 = 0x632, ISO_2022_JP = 0x820, EUC_JP = 0x920, EUC_CN = 0x930, EUC_TW = 0x931, EUC_KR = 0x940
    case shiftJIS = 0xa01, KOI8_R = 0xa02, big5 = 0xa03, HZ_GB_2312 = 0xa05, big5_HKSCS_1999 = 0xa06
}
/// The raw value of a `String.Encoding`.
public func CFStringConvertEncodingToNSStringEncoding(_ encoding: CFStringEncoding) -> UInt {
    let known: [CFStringEncoding: String.Encoding] = [
        0: .macOSRoman, 0x500: .windowsCP1252, 0x201: .isoLatin1, 0xb01: .nextstep, 0x600: .ascii, 0x100: .unicode, 0x0800_0100: .utf8, 0xbff: .nonLossyASCII,
        0x1000_0100: .utf16BigEndian, 0x1400_0100: .utf16LittleEndian, 0x0c00_0100: .utf32, 0x1800_0100: .utf32BigEndian, 0x1c00_0100: .utf32LittleEndian,
        0x202: .isoLatin2, 0x501: .windowsCP1250, 0x502: .windowsCP1251, 0x503: .windowsCP1253, 0x504: .windowsCP1254,
        0x820: .iso2022JP, 0x920: .japaneseEUC, 0x420: .shiftJIS,
    ]
    return known[encoding]?.rawValue ?? UInt(0x8000_0000 | encoding)
}
