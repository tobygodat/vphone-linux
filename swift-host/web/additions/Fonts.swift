import Foundation

/// Cairo's own text calls draw a whole string in one font, so each script gets the font that has it.
func fontRuns(_ text: String, _ family: String) -> [(text: String, family: String)] {
    var runs: [(text: String, family: String)] = []
    for character in text {
        let first = character.unicodeScalars.first!
        let face = switch first.value {
        case 0x1F000...0x1FAFF: "Noto Color Emoji"
        case _ where first.value > 0xFF && first.properties.isEmojiPresentation: "Noto Color Emoji"
        case 0x2E80...0xD7FF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x3FFFF: "Droid Sans Fallback"
        default: family
        }
        if runs.last?.family == face { runs[runs.count - 1].text.append(character) } else { runs.append((String(character), face)) }
    }
    return runs
}
