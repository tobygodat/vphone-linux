import Foundation
@_spi(Resources) import SwiftUI

// What Foundation on Linux leaves out of AttributedString: Markdown and the attributes that SwiftUI draws.

public struct InlinePresentationIntent: OptionSet, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let emphasized = Self(rawValue: 1), stronglyEmphasized = Self(rawValue: 2), code = Self(rawValue: 4)
    public static let strikethrough = Self(rawValue: 32), softBreak = Self(rawValue: 64), lineBreak = Self(rawValue: 128)
}

extension AttributeScopes {
    public struct SwiftUIAttributes: AttributeScope {
        public enum FontAttribute: AttributedStringKey { public typealias Value = Font; public static let name = "SwiftUI.Font" }
        public enum ForegroundColorAttribute: AttributedStringKey { public typealias Value = Color; public static let name = "SwiftUI.ForegroundColor" }
        public enum BackgroundColorAttribute: AttributedStringKey { public typealias Value = Color; public static let name = "SwiftUI.BackgroundColor" }
        public enum UnderlineStyleAttribute: AttributedStringKey { public typealias Value = Text.LineStyle; public static let name = "SwiftUI.UnderlineStyle" }
        public enum StrikethroughStyleAttribute: AttributedStringKey { public typealias Value = Text.LineStyle; public static let name = "SwiftUI.StrikethroughStyle" }
        public enum KerningAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.Kern" }
        public enum TrackingAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.Tracking" }
        public enum BaselineOffsetAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.BaselineOffset" }
        public enum IntentAttribute: AttributedStringKey { public typealias Value = InlinePresentationIntent; public static let name = "NSInlinePresentationIntent" }

        public let font: FontAttribute
        public let foregroundColor: ForegroundColorAttribute
        public let backgroundColor: BackgroundColorAttribute
        public let underlineStyle: UnderlineStyleAttribute
        public let strikethroughStyle: StrikethroughStyleAttribute
        public let kern: KerningAttribute
        public let tracking: TrackingAttribute
        public let baselineOffset: BaselineOffsetAttribute
        public let inlinePresentationIntent: IntentAttribute
    }
    public var swiftUI: SwiftUIAttributes.Type { SwiftUIAttributes.self }
}

extension AttributeDynamicLookup {
    public subscript<Key: AttributedStringKey>(dynamicMember path: KeyPath<AttributeScopes.SwiftUIAttributes, Key>) -> Key { self[Key.self] }
}

extension AttributedString {
    public struct MarkdownParsingOptions: Sendable {
        public enum InterpretedSyntax: Sendable { case full, inlineOnly, inlineOnlyPreservingWhitespace }
        public enum FailurePolicy: Sendable { case throwError, returnPartiallyParsedIfPossible }
        public var allowsExtendedAttributes: Bool
        public var interpretedSyntax: InterpretedSyntax
        public var failurePolicy: FailurePolicy
        public var languageCode: String?

        public init(
            allowsExtendedAttributes: Bool = false, interpretedSyntax: InterpretedSyntax = .full, failurePolicy: FailurePolicy = .throwError,
            languageCode: String? = nil
        ) {
            (self.allowsExtendedAttributes, self.interpretedSyntax) = (allowsExtendedAttributes, interpretedSyntax)
            (self.failurePolicy, self.languageCode) = (failurePolicy, languageCode)
        }
    }

    public init(markdown: String, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        self.init()
        for block in Self.blocks(of: markdown, options.interpretedSyntax) {
            for run in Markdown.runs(block) {
                var part = AttributedString(run.text)
                var intent: InlinePresentationIntent = []
                if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
                if run.style.contains(.slanted) { intent.insert(.emphasized) }
                if run.style.contains(.code) { intent.insert(.code) }
                if run.style.contains(.gone) { intent.insert(.strikethrough) }
                if !intent.isEmpty { part.inlinePresentationIntent = intent }
                if let address = run.link { part.link = URL(string: address, relativeTo: baseURL) }
                self += part
            }
        }
    }
    public init(markdown: Data, options: MarkdownParsingOptions = .init(), baseURL: URL? = nil) throws {
        try self.init(markdown: String(decoding: markdown, as: UTF8.self), options: options, baseURL: baseURL)
    }

    /// Texts of their own style rules. In full Markdown, one line break in a paragraph is a space. Inline syntax keeps it, as recorded.
    private static func blocks(of source: String, _ syntax: MarkdownParsingOptions.InterpretedSyntax) -> [String] {
        func joined(_ lines: [Substring]) -> String {
            lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        }
        switch syntax {
        case .inlineOnly, .inlineOnlyPreservingWhitespace: return [source]
        case .full:
            // Text shows headings, items and paragraphs one after another, without breaks or marks between them.
            var blocks: [[Substring]] = [[]]
            for line in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                if let mark = line.firstMatch(of: /^\s{0,3}(?:#{1,6}|[-*+]|\d{1,9}[.)])\s+/) {
                    blocks.append([line[mark.range.upperBound...]])
                    if line.contains(/^\s*#/) { blocks.append([]) }
                } else if line.allSatisfy(\.isWhitespace) {
                    blocks.append([])
                } else {
                    blocks[blocks.count - 1].append(line)
                }
            }
            return blocks.map(joined).filter { !$0.isEmpty }
        }
    }
}

extension Text {
    /// The text with the attributes that SwiftUI draws. A link has the accent color, but a check can't open it.
    @_disfavoredOverload public init(_ attributed: AttributedString) {
        var texts: [Text] = []
        for run in attributed.runs {
            var text = Text(verbatim: String(attributed[run.range].characters))
            let intent = run.inlinePresentationIntent ?? []
            if let font = run.font { text = text.font(font) }
            if intent.contains(.stronglyEmphasized) { text = text.bold() }
            if intent.contains(.emphasized) { text = text.italic() }
            if intent.contains(.code) { text = text.monospaced() }
            if let line = run.strikethroughStyle { text = text.strikethrough(pattern: line.pattern, color: line.color) }
            else if intent.contains(.strikethrough) { text = text.strikethrough() }
            if let line = run.underlineStyle { text = text.underline(pattern: line.pattern, color: line.color) }
            if let color = run.foregroundColor ?? (run.link == nil ? nil : .accentColor) { text = text.foregroundColor(color) }
            if let kern = run.kern { text = text.kerning(Double(kern)) }
            if let tracking = run.tracking { text = text.tracking(Double(tracking)) }
            if let offset = run.baselineOffset { text = text.baselineOffset(Double(offset)) }
            if run.backgroundColor != nil { SideEffects.ignore("AttributedString.backgroundColor") }
            texts.append(text)
        }
        // As recorded, an empty one is as high as a line of UIKit's default 12-point font.
        self = texts.first.map { texts.dropFirst().reduce($0, +) } ?? Text(verbatim: "").font(.system(size: 12))
    }
}
