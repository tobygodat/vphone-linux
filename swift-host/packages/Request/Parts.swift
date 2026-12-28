import SwiftUI

/// Keeps the two views of a RequestView apart: its content and its placeholder. The host has no TupleView.
@MainActor @resultBuilder public enum PartsBuilder {
    public static func buildExpression(_ view: some View) -> Group { Group { view } }
    public static func buildBlock(_ parts: Group...) -> [Group] { parts }
    public static func buildOptional(_ parts: [Group]?) -> Group { ViewBuilder.buildOptional(parts.map(joined)) }
    public static func buildEither(first: [Group]) -> Group { ViewBuilder.buildEither(first: joined(first)) }
    public static func buildEither(second: [Group]) -> Group { ViewBuilder.buildEither(second: joined(second)) }
    public static func buildLimitedAvailability(_ parts: [Group]) -> Group { joined(parts) }

    private static func joined(_ parts: [Group]) -> Group {
        parts.dropFirst().reduce(parts.first ?? Group {}) { ViewBuilder.buildBlock($0, $1) }
    }
}
