"""The colors of dark mode: Apple's own from the ColorValues and UIColorValues recordings, and those of the host's own drawing."""

from render import COLORS, PHONE_COLORS, Palette

DARK_COLORS = Palette({
    **PHONE_COLORS,
    "primary": "#fff", "secondary": "#ebebf599", "accentColor": "#0091ff", "red": "#ff4245", "orange": "#ff9230",
    "yellow": "#ffd600", "green": "#30d158", "mint": "#00dac3", "teal": "#00d2e0", "cyan": "#3cd3fe", "blue": "#0091ff",
    "indigo": "#6d7cff", "purple": "#db34f2", "pink": "#ff375f", "brown": "#b78a66", "background": "#000", "groupBox": "#1c1c1e",
}, dark=True)

# What the drawing code writes for light mode, and what takes its place in the dark.
DARK = {
    "#fff": "#1c1c1e",  # a sheet, a row on a card
    "#ffffff": "#000",  # a plain list
    "#fffefa": "#000",
    "#f2f2f7": "#000",  # behind cards
    "#0003": "#0000007a",  # over the screen behind a sheet or an alert
    "#0000001f": "#00000049",  # over a sheet that another one covers
    "#e6e6e7": "#202020",  # a sheet below its full height
    "#e9ecee": "#1f2223",  # an alert
    "#cecece": "#3c3c3c",  # its buttons
    "#fdfeff": "#1f2121",  # a dialog
    "#dfdfdf": "#3c3c3c",  # its buttons
    "#fbfbfd": "#2c2c2e",  # a menu
    "#c6c6c8": "#38383a",  # a separator
    "#d1d1d6": "#3a3a3c",  # a selected row
    "#3c3c434d": "#ebebf54c",  # third level, placeholder
    "#3c3c432e": "#ebebf528",
    "#3c3c4316": "#ebebf514",
    "#76768018": "#76768030",
    "#d5d7dd": "#2b2b2d",  # the keyboard
    "#cccccc": "#333333",  # the border of a field
    "#fdfdfd": "#202020",  # tool bar buttons and the tab bar
    "#0000002e": "#ffffff2e",  # a redacted text or symbol
    "#7676801f": "#7676803d",  # behind segments and the chosen row of a wheel
    "#ffffffff": "#5a5a5f",  # the chosen segment
    "#76768024": "#000000b0",  # the selected tab
    "#76768029": "#76768052",
    "#78788033": "#7878805b",  # behind a progress bar
    "#30303848": "#78787d94",  # a switch that is off
    "#000": "#fff",
}


# What glass and materials make of the color behind them, in light and in dark mode, fitted to the BarBackdrops, BarColors,
# MaterialBackdrops and SurfaceColors recordings: their own brightness, how much of the brightness behind them they let through and how
# that changes toward white, and the same two for how far each part of the color is from its brightness.
THROUGH = {
    "bar": ((170, 0.705, -0.332, 0.243, 0.0571), (33.4, 0.479, -0.323, 0.503, -0.007)),
    "ultraThin": ((87.5, 0.672, -0.0547, 0.55, 0.0024), (30.5, 0.51, 0.0638, 0.547, 0)),
    "thin": ((143, 0.505, -0.107, 0.526, 0.0389), (32.3, 0.314, 0.0452, 0.542, -0.003)),
    "regular": ((196, 0.238, -0.0391, 0.434, -0.103), (34.1, 0.273, -0.0901, 0.375, 0.0112)),
    "thick": ((232, 0.103, -0.0486, 0.211, -0.0647), (31.6, 0.143, -0.123, 0.181, 0)),
    "glass": ((133, 0.503, -0.0313, 0.969, -0.0562), (31.8, 1, -0.399, 1.33, -0.445)),
    # Fitted to three colors of the GlassFrames recording, all in light mode.
    "clear": ((32, 0.982, -0.107, 1.06, 0),) * 2,
    "chosen": ((-51.4, 1.13, 0, 1.2, 0), (-17.7, 0.869, 0, 1.2, 0)),  # over the glass of the tab bar
}


def through(name, dark, back):
    """The color of a material over a color, both as red, green and blue."""
    if name == "chosen":
        back = through("glass", dark, back)
    own, bright, curve, color, fading = THROUGH[name][dark]
    level = 0.2126 * back[0] + 0.7152 * back[1] + 0.0722 * back[2]
    share = level / 255
    return [min(255, max(0, own + (bright + curve * share) * level + (color + fading * share) * (part - level))) for part in back]


def stained(tint, back):
    """The color of glass with a tint, over a color. As recorded, it is a little darker over dark colors."""
    share = (0.2126 * back[0] + 0.7152 * back[1] + 0.0722 * back[2]) / 255
    return [min(255, max(0, part - 32 + 31 * share)) for part in tint]


def vivid(tint, dark, behind):
    """The color of the chosen tab's name: its tint, darker or lighter by how much that has in common with the color behind it."""
    back = through("chosen", dark, behind)
    if dark:
        shift = 0.376 * sum(a * b for a, b in zip(tint, back)) / 255
    else:
        shift = -0.244 * sum((255 - a) * (255 - b) for a, b in zip(tint, back)) / 255
    return "#%02x%02x%02x" % tuple(round(min(255, max(0, part + shift))) for part in tint)


# In dark mode a sheet is lighter than the screen, and so is what is on it.
RAISED = {"#ffffff": "#1c1c1e", "#f2f2f7": "#1c1c1e", "#fff": "#2c2c2e"}


class Raised(Palette):
    """The colors on a sheet in dark mode, where the system's backgrounds are one shade lighter."""

    PAIRS = {"white|black": "#1c1c1e", "#f2f2f7|#000000": "#1c1c1e", "#f2f2f7|#1c1c1e": "#2c2c2e", "white|#1c1c1e": "#2c2c2e",
             "white|#2c2c2e": "#3a3a3c", "#f2f2f7|#2c2c2e": "#3a3a3c"}

    def __missing__(self, color):
        return self.PAIRS.get(color) or super().__missing__(color)


RAISED_COLORS = Raised(DARK_COLORS, dark=True)


def palette(phone, dark, raised=False):
    return (RAISED_COLORS if raised else DARK_COLORS) if dark else PHONE_COLORS if phone else COLORS
