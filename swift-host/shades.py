"""The colors of dark mode: Apple's own from the ColorValues and UIColorValues recordings, and those of the host's own drawing."""

from render import COLORS, PHONE_COLORS, Palette

DARK_COLORS = Palette({
    **PHONE_COLORS,
    "primary": "#fff", "secondary": "#ebebf599", "accentColor": "#0091ff", "red": "#ff4245", "orange": "#ff9230",
    "yellow": "#ffd600", "green": "#30d158", "mint": "#00dac3", "teal": "#00d2e0", "cyan": "#3cd3fe", "blue": "#0091ff",
    "indigo": "#6d7cff", "purple": "#db34f2", "pink": "#ff375f", "brown": "#b78a66",
}, dark=True)

# What the drawing code writes for light mode, and what takes its place in the dark.
DARK = {
    "#fff": "#1c1c1e",  # a sheet, a row on a card
    "#ffffff": "#000",  # a plain list
    "#fffefa": "#000",
    "#f2f2f7": "#000",  # behind cards
    "#0003": "#0000007a",  # over the screen behind a sheet or an alert
    "#e6e6e7": "#202020",  # a sheet below its full height
    "#e9ecee": "#1f2223",  # an alert
    "#cecece": "#3c3c3c",  # its buttons
    "#fdfeff": "#1f2121",  # a dialog
    "#dfdfdf": "#3c3c3c",  # its buttons
    "#fbfbfd": "#2c2c2e",  # a menu
    "#c6c6c8": "#38383a",  # a separator
    "#3c3c434d": "#ebebf54c",  # third level, placeholder
    "#3c3c432e": "#ebebf528",
    "#3c3c4316": "#ebebf514",
    "#76768018": "#76768030",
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


# What glass and materials make of the color behind them, in light and in dark mode, fitted to the BarColors and SurfaceColors
# recordings: their own brightness, how much of the brightness behind them they let through, and how much of its color.
THROUGH = {
    "bar": ((233.5, 0.047, 0.142), (33.8, 0.022, 0.191)),
    "ultraThin": ((88.8, 0.615, 0.548), (29.2, 0.573, 0.529)),
    "thin": ((144.4, 0.402, 0.561), (30.2, 0.369, 0.532)),
    "regular": ((198.1, 0.188, 0.355), (34, 0.202, 0.392)),
    "thick": ((233.5, 0.047, 0.142), (33.8, 0.022, 0.191)),
    "glass": ((136, 0.459, 0.935), (32, 0.817, 1.13)),
    "chosen": ((103, 0.517, 1.13), (10, 0.71, 1.35)),
}


def through(name, dark, back):
    """The color of a material over a color, both as red, green and blue."""
    own, bright, color = THROUGH[name][dark]
    level = 0.2126 * back[0] + 0.7152 * back[1] + 0.0722 * back[2]
    return [min(255, max(0, own + bright * level + color * (part - level))) for part in back]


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
