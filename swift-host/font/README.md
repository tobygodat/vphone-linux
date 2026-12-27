# Text as wide as on an iPhone

[text.py](../text.py) measures and breaks text with [Inter](https://github.com/rsms/inter) 4.1, an open font under the [SIL Open Font License 1.1](OFL.txt), and corrects the result toward iOS. The drawings use the same font, stretched to the measured width of each line.

| File | What it is |
| --- | --- |
| `metrics.json` | Inter's own advances at four weights, and its kerning between classes of characters. Optical size 22 |
| `Inter.woff2` | The same font for drawing, reduced to European Latin letters, punctuation and a few symbols (45 KB) |
| `fitted.json` | The correction: one scale for each weight, one letter spacing for each size, one value for all digits, two for each other font design, and one for each script that Inter lacks |
| `make.py` | Makes the first two from the official release |
| `fit.py` | Makes the third from [swiftui-reference](https://github.com/tobygodat/swiftui-reference), and says how close it is |

Nothing here comes from Apple's font files. The recordings hold only the width and height that iOS gave to whole strings of our own, and the correction has no value for a single letter.

## How close it is

Widths within 1 point of iOS 27.2 on an iPhone 17 Pro, for strings that were not used to fit:

| TextCheck | Within 1 point | Median difference |
| --- | ---: | ---: |
| System font to 22 points | 496 of 560 | 0.42% |
| System font above 22 points | 65 of 117 | 0.60% |
| Italic | 15 of 20 | 0.51% |
| Monospaced | 20 of 20 | 0.00% |
| Rounded | 16 of 34 | 0.97% |
| Serif | 2 of 20 | 2.41% |

Of 82 recorded paragraphs, 79 have Apple's height and 65 are within 1 point of its width. The rules for breaks were written with those paragraphs in view.

## What it does not do

- **Text that Inter lacks** gets an average width for its script: Chinese and Japanese, Korean, Arabic, Hebrew, Indic scripts, Thai, or 0.8 em for anything else. An emoji, including a flag or a family, has one width for each text size. These averages come from a few strings, so expect errors of a few percent. The drawing uses the viewer's fonts for such text, and for Greek, Cyrillic and Vietnamese, stretched to the measured width.
- **Rounded, serif and monospaced designs** are drawn with the viewer's fonts. Serif widths are the least accurate.
- **A word longer than its line** breaks wherever the line is full. iOS chooses other places, so such paragraphs can differ by a line. Thai also breaks anywhere.
- iOS sometimes moves a word down so that a paragraph does not end in one short word. Ours does so when that word is narrower than a sixth of the line, a limit chosen from few examples.
- Single SVG files name the font but do not contain it. Without Inter installed, a viewer uses another font at the same widths. The preview and saved replays bring the font.

## Make them again

```sh
pip install fonttools brotli uharfbuzz numpy
python3 make.py Inter-4.1.zip                # from github.com/rsms/inter/releases/tag/v4.1
python3 fit.py path/to/swiftui-reference     # fits, then prints how close it is
```
