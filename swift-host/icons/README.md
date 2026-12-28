# Icons that stand in for system symbols

Apple's symbols may not be used outside of Apple's platforms, so nothing here comes from them: no artwork, no font and no measurement of a drawing. The one thing recorded is the width and height that iOS gives a whole `Image(systemName:)`, as an app of ours prints them. [icons.py](../icons.py) draws an icon from [Phosphor](https://github.com/phosphor-icons/core) for each symbol name that apps use. These are stand-ins. They show a star for `star`, not Apple's star.

| File | What it is |
| --- | --- |
| `names.txt` | The symbol names and the icon for each, with its grammar at the top |
| `frames.txt` | The frame of 1,450 names at 17 points on iOS 27.2, from the case `SymbolSizes` of [swiftui-reference](https://github.com/tobygodat/swiftui-reference). 29 of them are not symbols there |
| `icons.json` | The paths of those icons and the frames, made by `make.py` |
| `make.py` | Makes `icons.json` from both lists and Phosphor at commit `2b75f3a`, after checking its hash |
| `swift_sizes.py` | Copies the frames to [../SymbolTable.swift](../SymbolTable.swift), with which an app measures its own rows to find those in view |
| `LICENSE.txt` | Phosphor's MIT licence |

## How an icon is drawn

- Each icon is drawn from its lines, so its line width follows the weight of the font. A name that ends in `.fill` uses Phosphor's solid drawing.
- `.circle`, `.square`, `.slash`, `.badge.*` and digits need no line in `names.txt`: `icons.py` puts them together from parts.
- `.hierarchical` fades the parts further back, `.palette` gives them the colors of `.foregroundStyle`, and `.multicolor` has colors for common symbols. We chose the layers and the colors ourselves, so they can differ from Apple's.
- The name stays in the drawing as text that is not painted, so a check of a drawing can still look for it.
- A name without an icon draws as a plate with its name. `symbols_without_icon` in the report lists them.

- iOS draws nothing for a name that it lacks, and gives it no size. So do we, if the name is one of the 29. `symbols_missing_on_ios` in the report lists them.

## Its frame

The recorded frame grows with the font size, `.imageScale` and the weight, by rules fitted to the case `SymbolScales`. Of its 294 frames at up to 24 points, 288 are within a point of iOS. Larger symbols can be a few points off, mostly in the thinnest and heaviest weights. A name that was not recorded gets a usual frame.

An icon keeps its own proportions and is centered in the frame, so it can leave more room on two sides than Apple's.

In a `VStack` with default spacing, a symbol has no gap to a text, a button, a label or another symbol. Above any other view it leaves 3 points, and below one 2. A symbol with a fixed height counts as another view. The cases `SymbolStacks` and `EdgeSpacing` recorded this.

A tab bar shows the solid form of a symbol that has one. That follows Apple's documentation and is not recorded.

## What an app carries

A pack takes only the icons whose names can come from the app's sources and data files, and no icon file if the app names no symbol. A name put together from other pieces, or fetched from a server, can miss its icon there and draws as a plate.

## Adding a name

Add a line to `names.txt`, then run `make.py` as its first lines say. If frames changed, run `python3 swift_sizes.py` too. It needs `fonttools`. `tests/test_vphone_dswift_icons.py` checks that every name draws.

`applelogo` has a size but no icon on purpose. It is Apple's trademark, so it stays a plate with its name.
