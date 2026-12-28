# Text as wide as on an iPhone

[text.py](../text.py) measures and breaks text with [Inter](https://github.com/rsms/inter) 4.1, an open font under the [SIL Open Font License 1.1](OFL.txt), and corrects the result toward iOS. Serif text is measured with [Source Serif 4](https://github.com/adobe-fonts/source-serif) under [the same licence](OFL-SourceSerif.txt). The drawings use the same two fonts, stretched to the measured width of each line.

The web engine follows the same rules in Swift, in [web/additions/Text.swift](../web/additions/Text.swift), with these numbers compiled in. After a change to a rule in `text.py`, change it there too: `test_text_has_the_default_hosts_size` in `tests/test_vphone_dswift_web.py` compares the two.

| File | What it is |
| --- | --- |
| `metrics.json` | Inter's own advances at four weights and optical sizes 22 and 28, and its kerning between classes of characters. Text from 24 points, and all rounded text, uses size 28 |
| `serif.json` | The same for Source Serif 4 at optical size 22, for European Latin letters and punctuation. Read only when an app has serif text |
| `Inter.woff2` | The same font for drawing, reduced to European Latin letters, punctuation and a few symbols (45 KB) |
| `SourceSerif.woff2` | Source Serif 4 for drawing, reduced to the same characters (58 KB). Saved replays hold it only if they show serif text |
| `fitted.json` | The correction: one scale for each weight, one letter spacing for each size, two values for digits (up to 22 points and above), one for word spaces, a few for each other font design, and one for each script that Inter lacks |
| `swift_advances.py` | Makes [../Advances.swift](../Advances.swift), with which an app measures its own rows to find those in view. It has no kerning, so its widths are a little less exact |
| `make.py` | Makes the first four from the two fonts |
| `fit.py` | Makes `fitted.json` from [swiftui-reference](https://github.com/tobygodat/swiftui-reference), and says how close it is |

Nothing here comes from Apple's font files. The recordings hold only the width and height that iOS gave to whole strings of our own, and the correction has no value for a single letter.

## How close it is

Widths within 1 point of iOS 27.2 on an iPhone 17 Pro, for strings that were not used to fit:

| TextCheck | Within 1 point | Median difference |
| --- | ---: | ---: |
| System font to 22 points | 512 of 560 | 0.37% |
| System font above 22 points | 83 of 117 | 0.43% |
| Italic | 17 of 20 | 0.47% |
| Monospaced | 20 of 20 | 0.00% |
| Rounded | 25 of 34 | 0.48% |
| Serif | 11 of 20 | 0.72% |

Of 82 recorded paragraphs, 79 have Apple's height and 65 are within 1 point of its width. The rules for breaks were written with those paragraphs in view.

## What it does not do

- **Text that Inter lacks** gets an average width for its script: Chinese and Japanese, Korean, Arabic, Hebrew, Indic scripts, Thai, or 0.8 em for anything else. An emoji, including a flag or a family, has one width for each text size. These averages come from a few strings, so expect errors of a few percent. The drawing uses the viewer's fonts for such text, and for Greek, Cyrillic and Vietnamese, stretched to the measured width.
- **Rounded, monospaced and italic serif text** is drawn with the viewer's fonts, stretched to the measured width. The web engine draws all serif text that way. Serif widths are the least accurate. Serif text outside European Latin takes Inter's widths.
- **A word longer than its line** breaks wherever the line is full. iOS chooses other places, so such paragraphs can differ by a line. Thai also breaks anywhere.
- iOS sometimes moves a word down so that a paragraph does not end in one short word. Ours does so when that word is narrower than a sixth of the line, a limit chosen from few examples.
- Single SVG files name the font but do not contain it. Without it installed, a viewer uses another font at the same widths. The preview and saved replays bring the fonts.

## Make them again

```sh
pip install fonttools brotli uharfbuzz numpy
# Inter-4.1.zip is from github.com/rsms/inter/releases/tag/v4.1. SourceSerif4.ttf is SourceSerif4[opsz,wght].ttf in
# ofl/sourceserif4 of github.com/google/fonts at b1748ccf964b7a3507317005b54e34c421cd2337.
python3 make.py Inter-4.1.zip SourceSerif4.ttf
python3 fit.py path/to/swiftui-reference     # fits, then prints how close it is
python3 swift_advances.py path/to/swiftui-reference
```
