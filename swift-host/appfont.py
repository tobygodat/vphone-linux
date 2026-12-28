"""Read the names, line height, widths and kerning of a font file that an app ships (TrueType or OpenType)."""

import json
import re
import struct
from pathlib import Path

FILE = re.compile(r"[0-9a-f]{24}\.(?:ttf|otf)")
LIST = "vphone-fonts.json"


class Face:
    """One font file. Every number is in ems. Raises ValueError if the file is not a font that can be read."""

    def __init__(self, data):
        self.data = data
        self.remaining = 262144
        try:
            if data[:4] not in (b"\0\1\0\0", b"OTTO", b"true"):
                raise ValueError("expected a TrueType or OpenType font")
            self.tables = {data[at : at + 4]: self.unpack(">II", at + 8) for at in range(12, 12 + 16 * self.short(4), 16)}
            if any(start + length > len(data) for start, length in self.tables.values()):
                raise ValueError("truncated font table")
            head, hhea, post = (self.table(name) for name in (b"head", b"hhea", b"post"))
            self.em = self.short(head + 18)
            if not self.em:
                raise ValueError("no size")
            ascent, descent, gap = self.unpack(">hhh", hhea + 4)
            if ascent <= descent:
                raise ValueError("no line height")
            self.ascent, self.descent, self.gap = ascent / self.em, -descent / self.em, max(0, gap) / self.em
            self.italic = self.unpack(">i", post + 4)[0] != 0
            self.weight = self.short(self.table(b"OS/2") + 4) if b"OS/2" in self.tables else 400
            # Only later versions of the table have the height of capital letters.
            new = b"OS/2" in self.tables and self.short(self.table(b"OS/2")) > 1
            self.cap = self.short(self.table(b"OS/2") + 88) / self.em if new else self.ascent - 0.27
            self.wide, self.metrics = self.short(hhea + 34), self.table(b"hmtx")
            if not self.wide:
                raise ValueError("no widths")
            self.family, self.full, self.name = self.names()
            self.chars = self.characters()
            self.pairs = self.kerning()
        except (struct.error, IndexError, KeyError, UnicodeDecodeError) as error:
            raise ValueError(f"damaged font: {error}") from None

    def entry(self, file):
        """What the list of an app's fonts says about this one."""
        return {"file": file, "full": self.full, "family": self.family, "weight": self.weight, "italic": self.italic}

    def account(self, count):
        """Bound the work of expanding ranges and following repeated references in an app's font."""
        if not 0 <= count <= self.remaining:
            raise ValueError("invalid or oversized font table")
        self.remaining -= count
        return count

    def unpack(self, form, at):
        return struct.unpack_from(form, self.data, at)

    def short(self, at):
        return struct.unpack_from(">H", self.data, at)[0]

    def shorts(self, at, count):
        return struct.unpack_from(f">{count}H", self.data, at)

    def table(self, name):
        if name not in self.tables:
            raise ValueError(f"no {name.decode()} table")
        return self.tables[name][0]

    def names(self):
        base = self.table(b"name")
        count, strings = self.shorts(base + 2, 2)
        found = {}
        for at in range(base + 6, base + 6 + 12 * count, 12):
            platform, _, language, name, length, offset = self.shorts(at, 6)
            if name in (1, 4, 6, 16) and name not in found and (platform, language) in ((1, 0), (3, 0x409)):
                raw = self.data[base + strings + offset : base + strings + offset + length]
                found.setdefault(name, raw.decode("utf-16-be" if platform == 3 else "mac-roman"))
        if 6 not in found:
            raise ValueError("no PostScript name")
        return found.get(16, found.get(1)), found.get(4), found[6]

    def characters(self):
        base, best = self.table(b"cmap"), None
        for at in range(base + 4, base + 4 + 8 * self.short(base + 2), 8):
            platform, encoding, offset = self.unpack(">HHI", at)
            form = self.short(base + offset)
            if (platform == 0 or platform == 3 and encoding in (1, 10)) and form in (4, 12) and (not best or form > best[0]):
                best = form, base + offset
        if not best:
            raise ValueError("no Unicode characters")
        form, at = best
        glyphs = {}
        if form == 12:
            for group in range(at + 16, at + 16 + 12 * self.unpack(">I", at + 12)[0], 12):
                first, last, glyph = self.unpack(">III", group)
                if last > 0x10FFFF or last < first or glyph + last - first > 0xFFFF:
                    raise ValueError("damaged character list")
                self.account(last - first + 1)
                glyphs.update(zip(range(first, last + 1), range(glyph, glyph + last - first + 1)))
            return glyphs
        count = self.short(at + 6) // 2
        ends, starts = self.shorts(at + 14, count), self.shorts(at + 16 + 2 * count, count)
        deltas, ranges = self.shorts(at + 16 + 4 * count, count), self.shorts(at + 16 + 6 * count, count)
        for index, (first, last, delta, place) in enumerate(zip(starts, ends, deltas, ranges)):
            self.account(last - first + 1)
            for code in range(first, min(last, 0xFFFE) + 1):
                glyph = self.short(at + 16 + 6 * count + 2 * index + place + 2 * (code - first)) if place else code
                if glyph:
                    glyphs[code] = glyph + delta & 0xFFFF
        return glyphs

    def advance(self, char):
        """The width of a character, or None if the font lacks it."""
        glyph = self.chars.get(ord(char))
        if not glyph:
            return None
        try:
            return self.short(self.metrics + 4 * min(glyph, self.wide - 1)) / self.em
        except struct.error:
            return None

    def kern(self, before, after):
        first, second = self.chars.get(ord(before)), self.chars.get(ord(after))
        if not first or not second:
            return 0
        if isinstance(self.pairs, dict):
            return self.pairs.get((first, second), 0) / self.em
        try:
            return sum(self.adjust(lookup, first, second) for lookup in self.pairs) / self.em
        except (struct.error, IndexError):
            return 0

    def kerning(self):
        """The pair lookups that Latin text uses by default, or the pairs of the older table."""
        if b"GPOS" in self.tables:
            base = self.table(b"GPOS")
            scripts, features, lookups = (base + offset for offset in self.shorts(base + 4, 3))
            known = {self.data[at : at + 4]: scripts + self.short(at + 4)
                     for at in range(scripts + 2, scripts + 2 + 6 * self.short(scripts), 6)}
            script = known.get(b"latn", known.get(b"DFLT"))
            language = script and self.short(script)
            if language:
                chosen = set()
                for index in self.shorts(script + language + 6, self.short(script + language + 4)):
                    at = features + 2 + 6 * index
                    if self.data[at : at + 4] == b"kern":
                        feature = features + self.short(at + 4)
                        chosen.update(self.shorts(feature + 4, self.account(self.short(feature + 2))))
                found = [self.subtables(lookups + self.short(lookups + 2 + 2 * index)) for index in sorted(chosen)]
                if any(found):
                    return found
        pairs = {}
        if b"kern" in self.tables:
            base = self.table(b"kern")
            version, count = self.shorts(base, 2)
            at = base + 4
            for _ in range(count if version == 0 else 0):
                _, length, coverage = self.shorts(at, 3)
                if coverage & 0xFF07 == 1:
                    for pair in range(at + 14, at + 14 + 6 * self.account(self.short(at + 6)), 6):
                        first, second, value = self.unpack(">HHh", pair)
                        pairs[first, second] = value
                if length < 6:
                    raise ValueError("damaged kerning table")
                at += length
        return pairs

    def subtables(self, lookup):
        kind, _, count = self.shorts(lookup, 3)
        result = []
        for offset in self.shorts(lookup + 6, self.account(count)):
            at, own = lookup + offset, kind
            if kind == 9:
                own, far = self.unpack(">HI", at + 2)
                at += far
            if own == 2:
                result.append((at, self.coverage(at + self.short(at + 2))))
        return result

    def coverage(self, at):
        form, count = self.shorts(at, 2)
        if form == 1:
            return {glyph: index for index, glyph in enumerate(self.shorts(at + 4, self.account(count)))}
        if form != 2:
            raise ValueError("unknown coverage format")
        found = {}
        for place in range(at + 4, at + 4 + 6 * count, 6):
            first, last, start = self.shorts(place, 3)
            self.account(last - first + 1)
            found.update(zip(range(first, last + 1), range(start, start + last - first + 1)))
        return found

    def group(self, at, glyph):
        form, first, count = self.shorts(at, 3)
        if form == 1:
            return self.short(at + 6 + 2 * (glyph - first)) if first <= glyph < first + count else 0
        low, high = 0, first
        while low < high:
            middle = (low + high) // 2
            start, end, value = self.shorts(at + 4 + 6 * middle, 3)
            if glyph < start:
                high = middle
            elif glyph > end:
                low = middle + 1
            else:
                return value
        return 0

    def adjust(self, lookup, first, second):
        """How far the first of two characters moves the second, from the first part of the lookup that knows them."""
        for at, covered in lookup:
            if first not in covered:
                continue
            form, _, one, two = self.shorts(at, 4)
            size = 2 * (bin(one).count("1") + bin(two).count("1"))
            skip = 2 * bin(one & 3).count("1")
            if form == 1:
                pairs = at + self.short(at + 10 + 2 * covered[first])
                low, high = 0, self.short(pairs)
                while low < high:
                    middle = (low + high) // 2
                    place = pairs + 2 + (2 + size) * middle
                    glyph = self.short(place)
                    if glyph == second:
                        return self.unpack(">h", place + 2 + skip)[0] if one & 4 else 0
                    low, high = (middle + 1, high) if glyph < second else (low, middle)
            elif form == 2:
                left, right, _, columns = self.shorts(at + 8, 4)
                place = at + 16 + size * (self.group(at + left, first) * columns + self.group(at + right, second))
                return self.unpack(">h", place + skip)[0] if one & 4 else 0
        return 0


class Typefaces:
    """The fonts of one app, read from its folder of assets when a text first uses them."""

    def __init__(self, folder, load=None):
        self.folder = folder
        self.load = load or (lambda name: (Path(folder) / name).read_bytes())
        self.faces, self.found, self.used = {}, {}, set()
        try:
            known = json.loads(self.load(LIST))
            self.known = {name: entry for name, entry in known.items() if FILE.fullmatch(entry["file"]) and type(entry["weight"]) is int}
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            self.known = {}

    def find(self, name, weight, italic):
        """The face for a font name, or None if the app has no such font."""
        key = name, weight, italic
        if key not in self.found:
            entry = self.choose(name, weight, italic)
            self.found[key] = entry and self.face(entry["file"])
        return self.found[key]

    def choose(self, name, weight, italic):
        """The font with a name in any case, or the one of its family that comes closest to another weight or to italic.
        A family's own name stands for its regular font."""
        name = name.casefold()
        fonts = list(self.known.items())
        entry = next((entry for own, entry in fonts if name in (own.casefold(), str(entry.get("full")).casefold())), None)
        family_name = entry.get("family") if entry else name
        if not family_name:
            return entry
        family = [other for _, other in fonts if str(other.get("family")).casefold() == str(family_name).casefold()]
        if entry and weight == 400:
            weight = entry["weight"]
        slanted = italic or bool(entry and entry.get("italic"))
        return min(family, key=lambda other: (other.get("italic") != slanted, abs(other["weight"] - weight), other is not entry),
                   default=entry)

    def face(self, file):
        if file not in self.faces:
            try:
                self.faces[file] = Face(self.load(file))
                self.faces[file].file = file
                self.used.add(file)
            except (OSError, ValueError):
                self.faces[file] = None
        return self.faces[file]
