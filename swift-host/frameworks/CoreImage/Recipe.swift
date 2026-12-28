import Foundation
@_spi(Resources) import CoreGraphics
@_spi(Resources) import SwiftUI

func reached(_ call: String, _ note: String) {
    if Thread.isMainThread { MainActor.assumeIsolated { SideEffects.reached(call, note) } } else { DispatchQueue.main.async { SideEffects.reached(call, note) } }
}

func toLight(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
func encoded(_ value: Double) -> Double { value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055 }
/// How bright a color is, in linear light.
let brightness: [Double] = [0.2126, 0.7152, 0.0722]

/// Rows of factors for red, green, blue, opacity and one, as in SVG. Core Image counts in linear light, too.
struct ColorMatrix: Sendable {
    var values: [Double]
    static let identity = ColorMatrix(rows: [[1, 0, 0], [0, 1, 0], [0, 0, 1]])
    static let gray = ColorMatrix(rows: [brightness, brightness, brightness])

    init(_ values: [Double]) { self.values = values }
    init(rows: [[Double]], add: [Double] = [0, 0, 0]) { values = (0..<3).flatMap { rows[$0] + [0, add[$0]] } + [0, 0, 0, 1, 0] }

    /// This one, and then the other.
    func then(_ next: ColorMatrix) -> ColorMatrix {
        ColorMatrix((0..<20).map { index in
            let (row, column) = (index / 5 * 5, index % 5)
            return (0..<4).reduce(column == 4 ? next.values[row + 4] : 0) { $0 + next.values[row + $1] * values[$1 * 5 + column] }
        })
    }
    func callAsFunction(_ c: SIMD4<Double>) -> SIMD4<Double> {
        var result = SIMD4<Double>()
        for row in 0..<4 {
            result[row] = values[row * 5 + 4]
            for column in 0..<4 { result[row] += values[row * 5 + column] * c[column] }
        }
        return result
    }
}

/// A change of every color by itself.
indirect enum Step: Sendable {
    case matrix(ColorMatrix)
    case gamma(Double)
    /// What becomes of red, green and blue from 0 to 1, in equal parts.
    case curves([[Double]])
    /// So much of the steps, and the rest as before.
    case part(Double, [Step])

    func callAsFunction(_ c: SIMD4<Double>) -> SIMD4<Double> {
        switch self {
        case .matrix(let matrix): return matrix(c)
        case .gamma(let power): return SIMD4(pow(max(0, c[0]), power), pow(max(0, c[1]), power), pow(max(0, c[2]), power), c[3])
        case .curves(let curves):
            var result = c
            for channel in 0..<3 {
                let curve = curves[channel], place = min(max(c[channel], 0), 1) * Double(curve.count - 1), index = min(Int(place), curve.count - 2)
                result[channel] = curve[index] + (curve[index + 1] - curve[index]) * (place - Double(index))
            }
            return result
        case .part(let share, let steps): return c + (steps.reduce(c) { $1($0) } - c) * share
        }
    }
}

/// Pixels that are known: red, green, blue and opacity, from the top left, not multiplied.
struct Bitmap: Sendable {
    let width: Int, height: Int
    var values: [UInt8]
    /// Codes keep their squares at any size. Other pixels run into each other.
    var isSharp = false

    /// A PNG file without compression.
    var png: Data {
        var table: [UInt32] = []
        for index in 0..<256 as Range<UInt32> { table.append((0..<8).reduce(index) { value, _ in value & 1 == 1 ? 0xedb8_8320 ^ value >> 1 : value >> 1 }) }
        func bytes(_ value: Int, _ count: Int = 4) -> [UInt8] { (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        func chunk(_ name: String, _ content: [UInt8]) -> [UInt8] {
            let body = Array(name.utf8) + content
            let sum = body.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 255)] ^ $0 >> 8 } ^ .max
            return bytes(content.count) + body + bytes(Int(sum))
        }
        var isGray = true
        for at in stride(from: 0, to: values.count, by: 4) where isGray {
            let red = values[at]
            isGray = values[at + 1] == red && values[at + 2] == red && values[at + 3] == 255
        }
        var rows: [UInt8] = []
        rows.reserveCapacity(height * (width * (isGray ? 1 : 4) + 1))
        for row in 0..<height {
            rows.append(0)
            let line = values[row * width * 4..<(row + 1) * width * 4]
            if isGray { rows.append(contentsOf: stride(from: line.startIndex, to: line.endIndex, by: 4).lazy.map { line[$0] }) } else { rows.append(contentsOf: line) }
        }
        var packed: [UInt8] = [0x78, 0x01], (a, b) = (1, 0)
        for start in stride(from: 0, to: rows.count, by: 65535) {
            let part = rows[start..<min(start + 65535, rows.count)]
            packed.append(part.endIndex == rows.count ? 1 : 0)
            for value in [part.count, ~part.count] { packed += [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)] }
            packed += part
        }
        for byte in rows { (a, b) = ((a + Int(byte)) % 65521, (a + Int(byte) + b) % 65521) }
        packed += bytes(b << 16 | a)
        var file: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        file += chunk("IHDR", bytes(width) + bytes(height) + [8, isGray ? 0 : 6, 0, 0, 0])
        file += chunk("IDAT", packed)
        file += chunk("IEND", [])
        return Data(file)
    }
}

/// How a picture comes about, counted in pixels from the bottom left. Nothing is computed until a context asks.
indirect enum Recipe: @unchecked Sendable {
    case empty
    case picture(CGImage)
    case pixels(Bitmap)
    case color(CIColor)
    case linear(CGPoint, CGPoint, [SIMD4<Double>])
    case radial(CGPoint, Double, Double, [SIMD4<Double>])
    case steps([Step], Recipe)
    case blur(Double, Recipe)
    case blend(Blend, Recipe, Recipe)
    /// The mask counts by its green, or by its opacity.
    case masked(Recipe, Recipe, by: Recipe, isAlpha: Bool)
    case transform(CGAffineTransform, Recipe)
    case crop(CGRect, Recipe)
    /// The edges go on forever.
    case clamped(Recipe)
    case average(CGRect, Recipe)

    var extent: CGRect {
        switch self {
        case .empty: .null
        case .picture(let picture): CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        case .pixels(let bitmap): CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height)
        case .radial(let center, let small, let large, let colors) where colors[1][3] == 0 && large >= small:
            CGRect(x: center.x - large, y: center.y - large, width: 2 * large, height: 2 * large)
        case .color, .linear, .radial, .clamped: .infinite
        case .steps(_, let input): input.extent
        case .blur(let sigma, let input): input.extent.isFinite ? input.extent.insetBy(dx: -3 * sigma, dy: -3 * sigma) : input.extent
        case .blend(let blend, let top, let bottom): blend.isInside ? top.extent.intersection(bottom.extent) : top.extent.union(bottom.extent)
        case .masked(let top, let bottom, _, _): top.extent.union(bottom.extent)
        case .transform(let change, let input): input.extent.isFinite ? input.extent.applying(change) : input.extent
        case .crop(let rect, let input): input.extent == .infinite ? rect : rect.intersection(input.extent)
        case .average: CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    /// The color at each place in linear light, or nil if a picture or blur is part of this: the host reads no pixels from those.
    var sampler: ((CGPoint) -> SIMD4<Double>)? {
        let none = SIMD4<Double>()
        switch self {
        case .empty: return { _ in none }
        case .picture, .blur: return nil
        case .pixels(let bitmap):
            let light = (0..<256).map { toLight(Double($0) / 255) }
            func pixel(_ x: Int, _ y: Int) -> SIMD4<Double> {
                let at = (y * bitmap.width + x) * 4, values = bitmap.values
                return SIMD4(light[Int(values[at])], light[Int(values[at + 1])], light[Int(values[at + 2])], Double(values[at + 3]) / 255)
            }
            return { point in
                let (x, y) = (Double(point.x), Double(bitmap.height) - Double(point.y))
                guard x >= 0, y >= 0, x < Double(bitmap.width), y < Double(bitmap.height) else { return none }
                let (left, top) = ((x - 0.5).rounded(.down), (y - 0.5).rounded(.down)), (dx, dy) = (x - 0.5 - left, y - 0.5 - top)
                if bitmap.isSharp || dx == 0 && dy == 0 { return pixel(Int(x), Int(y)) }
                // Between two pixels it counts in sRGB, before anything else.
                func near(_ x: Double, _ y: Double) -> SIMD4<Double> {
                    let at = (min(max(Int(y), 0), bitmap.height - 1) * bitmap.width + min(max(Int(x), 0), bitmap.width - 1)) * 4, values = bitmap.values
                    return (SIMD4(Double(values[at]), Double(values[at + 1]), Double(values[at + 2]), Double(values[at + 3])) / 255).multiplied
                }
                let above = near(left, top) * (1 - dx) + near(left + 1, top) * dx, below = near(left, top + 1) * (1 - dx) + near(left + 1, top + 1) * dx
                let color = (above * (1 - dy) + below * dy).divided
                return SIMD4(toLight(color[0]), toLight(color[1]), toLight(color[2]), color[3])
            }
        case .color(let color):
            let value = color.light
            return { _ in value }
        case .linear(let start, let end, let colors):
            let (dx, dy) = (end.x - start.x, end.y - start.y), length = dx * dx + dy * dy
            return { colors.mixed(length == 0 ? 0 : (($0.x - start.x) * dx + ($0.y - start.y) * dy) / length) }
        case .radial(let center, let small, let large, let colors):
            return { colors.mixed(large == small ? 0 : (hypot($0.x - center.x, $0.y - center.y) - small) / (large - small)) }
        case .steps(let steps, let input):
            guard let input = input.sampler else { return nil }
            return { point in
                let color = input(point)
                return color[3] == 0 ? color : steps.reduce(color) { $1($0) }.clamped(lowerBound: none, upperBound: SIMD4(repeating: 1))
            }
        case .blend(let blend, let top, let bottom):
            guard blend == .over, let top = top.sampler, let bottom = bottom.sampler else { return nil }
            return { mix(top($0), bottom($0)) }
        case .masked(let top, let bottom, let mask, let isAlpha):
            guard let top = top.sampler, let bottom = bottom.sampler, let mask = mask.sampler else { return nil }
            return { point in
                let m = mask(point), share = isAlpha ? m[3] : m[1] * m[3]
                return (top(point).multiplied * share + bottom(point).multiplied * (1 - share)).divided
            }
        case .transform(let change, let input):
            guard let input = input.sampler, abs(change.a * change.d - change.b * change.c) > 1e-12 else { return nil }
            let back = change.inverted()
            return { input($0.applying(back)) }
        case .crop(let rect, let input):
            guard let input = input.sampler else { return nil }
            return { $0.x >= rect.minX && $0.x < rect.maxX && $0.y >= rect.minY && $0.y < rect.maxY ? input($0) : none }
        case .clamped(let input):
            let area = input.extent
            guard let input = input.sampler else { return nil }
            guard area.isFinite, !area.isEmpty else { return input }
            return { input(CGPoint(x: min(max($0.x, area.minX), area.maxX - 0.5), y: min(max($0.y, area.minY), area.maxY - 0.5))) }
        case .average(let rect, let input):
            let area = rect.integral
            guard let input = input.sampler, area.isFinite, area.width > 0, area.height > 0 else { return nil }
            var sum = none, count = 0.0
            // Enough places for an average, whatever the size.
            let (dx, dy) = (max(1, (area.width / 256).rounded(.down)), max(1, (area.height / 256).rounded(.down)))
            for y in stride(from: area.minY + 0.5, to: area.maxY, by: dy) {
                for x in stride(from: area.minX + 0.5, to: area.maxX, by: dx) {
                    sum += input(CGPoint(x: x, y: y)).multiplied
                    count += 1
                }
            }
            let result = (sum / max(count, 1)).divided
            return { _ in result }
        }
    }

    /// The pixels in the rectangle, if they are known.
    func bitmap(in rect: CGRect) -> Bitmap? {
        guard let sampler else { return nil }
        let (width, height) = (Int(rect.width), Int(rect.height))
        var values: [UInt8] = []
        values.reserveCapacity(width * height * 4)
        // One more than a byte can tell apart, so that rounding stays right in the dark.
        let codes = (0...4096).map { UInt8((encoded(Double($0) / 4096) * 255).rounded()) }
        for y in 0..<height {
            for x in 0..<width {
                let color = sampler(CGPoint(x: rect.minX + Double(x) + 0.5, y: rect.maxY - Double(y) - 0.5))
                for channel in 0..<3 {
                    let value = min(max(color[channel], 0), 1)
                    values.append(value < 0.02 ? UInt8((encoded(value) * 255).rounded()) : codes[Int((value * 4096).rounded())])
                }
                values.append(UInt8((min(max(color[3], 0), 1) * 255).rounded()))
            }
        }
        return Bitmap(width: width, height: height, values: values)
    }
}

private func mix(_ top: SIMD4<Double>, _ bottom: SIMD4<Double>) -> SIMD4<Double> { (top.multiplied + bottom.multiplied * (1 - top[3])).divided }

extension SIMD4<Double> {
    /// Red, green and blue times the opacity, and back.
    var multiplied: Self { Self(self[0] * self[3], self[1] * self[3], self[2] * self[3], self[3]) }
    var divided: Self { self[3] == 0 ? Self() : Self(self[0] / self[3], self[1] / self[3], self[2] / self[3], self[3]) }
}
extension CGRect { var isFinite: Bool { !isNull && !isInfinite && width < 1e9 && height < 1e9 } }
extension CIColor { var light: SIMD4<Double> { SIMD4(toLight(Double(red)), toLight(Double(green)), toLight(Double(blue)), Double(alpha)) } }
extension [SIMD4<Double>] {
    /// The color between the first and the last one.
    func mixed(_ place: Double) -> SIMD4<Double> {
        let (first, last) = (self[0].multiplied, self[1].multiplied)
        return (first + (last - first) * Swift.min(Swift.max(place, 0), 1)).divided
    }
}

enum Blend: String, Sendable {
    case over, atop, `in`, out, plus
    case multiply, screen, overlay, darken, lighten, colorDodge = "color-dodge", colorBurn = "color-burn", softLight = "soft-light", hardLight = "hard-light"
    case difference, exclusion, hue, saturation, color, luminosity
    var isInside: Bool { self == .in }
}
