import CCairo
import Foundation
import WebGraphics

/// Cairo's own text calls draw a whole string in one font, so each script gets the font that has it.
private func fontRuns(_ text: String, _ family: String) -> [(text: String, family: String)] {
    var runs: [(text: String, family: String)] = []
    for character in text {
        let first = character.unicodeScalars.first!
        let face = switch first.value {
        case 0x1F000...0x1FAFF: "Noto Color Emoji"
        case _ where first.value > 0xFF && first.properties.isEmojiPresentation: "Noto Color Emoji"
        case 0x2E80...0xD7FF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x3FFFF: "Droid Sans Fallback"
        case _ where family == "Inter Variable" && !isDrawnByInter(first.value): "DejaVu Sans"
        default: family
        }
        if runs.last?.family == face { runs[runs.count - 1].text.append(character) } else { runs.append((String(character), face)) }
    }
    return runs
}

/// What Inter.woff2 has, from DRAWN in swift-host/font/make.py.
private func isDrawnByInter(_ code: UInt32) -> Bool {
    switch code {
    case 0x20...0x7E, 0xA0...0x17F, 0x218...0x21B, 0x2010...0x203A, 0x20A0...0x20BF, 0x2122, 0x2190...0x2193, 0x2212, 0x25A0...0x25CF,
         0x2605, 0x2606, 0x2713...0x2717: true
    default: false
    }
}

/// Draws text with an open font at the width it was measured at.
@MainActor func showText(_ context: OpaquePointer, _ text: String, _ font: DisplayFont, _ origin: CGPoint) {
    if let face = VphoneText.appFont?(font.family, font.weight, font.italic) {
        var fallback = font, x = origin.x
        fallback.family = "system"
        for (part, own) in face.runs(text) {
            if own {
                x += face.shape(part, size: font.size, tabular: font.tabularDigits, context: context, x: x, y: origin.y, spacing: font.letterSpacing)
            } else {
                showText(context, part, fallback, CGPoint(x: x, y: origin.y))
                x += VphoneText.width(part, family: fallback.family, size: font.size, weight: font.weight,
                                      italic: font.italic, tabular: font.tabularDigits) + Double(part.count) * font.letterSpacing
            }
        }
        return
    }
    let family = switch font.family {
    case "system-serif": "serif"
    case "system-monospaced": "monospace"
    default: "Inter Variable"
    }
    func width(_ text: String) -> Double {
        Double(VphoneText.width(text, family: font.family, size: font.size, weight: font.weight, italic: font.italic, tabular: font.tabularDigits))
    }
    let options = cairo_font_options_create()
    cairo_font_options_set_variations(options, "wght=\(font.weight)")
    cairo_set_font_options(context, options)
    cairo_font_options_destroy(options)
    var x = Double(origin.x)
    let spacing = Double(font.letterSpacing)
    let whole = spacing == 0 && !font.tabularDigits
    for run in fontRuns(text, family) {
        let bold = font.weight >= 600 && run.family != "Inter Variable"
        cairo_select_font_face(context, run.family, font.italic ? CAIRO_FONT_SLANT_ITALIC : CAIRO_FONT_SLANT_NORMAL,
                               bold ? CAIRO_FONT_WEIGHT_BOLD : CAIRO_FONT_WEIGHT_NORMAL)
        // Inter.woff2 has no italic letters, so lean the upright ones.
        var shape = cairo_matrix_t()
        cairo_matrix_init(&shape, Double(font.size), 0, font.italic && run.family == "Inter Variable" ? -0.17 * Double(font.size) : 0, Double(font.size), 0, 0)
        cairo_set_font_matrix(context, &shape)
        let emoji = run.family == "Noto Color Emoji"
        for text in whole && !emoji ? [run.text] : run.text.map({ String($0) }) {
            // Cairo can't join the parts of an emoji, such as a hand and its skin tone, so draw the first. A flag is two letters.
            let first = text.unicodeScalars.first!
            let part = emoji && !(0x1F1E6...0x1F1FF ~= first.value) ? String(first) : text
            var extents = cairo_text_extents_t()
            cairo_text_extents(context, part, &extents)
            let room = width(text)
            defer { x += room + spacing }
            if !whole {
                cairo_move_to(context, x + (room - extents.x_advance) / 2, Double(origin.y))
                cairo_show_text(context, part)
                continue
            }
            let stretch = extents.x_advance > 0 && room > 0 ? room / extents.x_advance : 1
            var glyphs: UnsafeMutablePointer<cairo_glyph_t>?
            var count: Int32 = 0
            // Each stretch needs a font of its own, which makes screens larger and slower to draw, so close widths only move the letters.
            if 0.9...1.1 ~= stretch, cairo_scaled_font_text_to_glyphs(
                cairo_get_scaled_font(context), 0, Double(origin.y), part, -1, &glyphs, &count, nil, nil, nil) == CAIRO_STATUS_SUCCESS {
                for index in 0..<Int(count) { glyphs![index].x = x + glyphs![index].x * stretch }
                cairo_show_glyphs(context, glyphs, count)
                cairo_glyph_free(glyphs)
                continue
            }
            cairo_save(context)
            cairo_translate(context, x, Double(origin.y))
            cairo_scale(context, stretch, 1)
            cairo_move_to(context, 0, 0)
            cairo_show_text(context, part)
            cairo_restore(context)
        }
    }
}
