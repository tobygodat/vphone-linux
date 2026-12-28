"""Makes the two small fonts of boxes that the tests use."""
import sys
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
def box(w,h):
    p=TTGlyphPen(None); p.moveTo((50,0)); p.lineTo((50,h)); p.lineTo((w-50,h)); p.lineTo((w-50,0)); p.closePath(); return p.glyph()
def make(style,weight,extra,path):
    chars={" ":300,**{c:500+extra for c in "abcdefghijklmnopqrstuvwxyz0123456789"},"A":700+extra,"V":700+extra}
    names={c:"space" if c==" " else f"u{ord(c):04X}" for c in chars}
    order=[".notdef",*names.values()]
    fb=FontBuilder(1000,isTTF=True); fb.setupGlyphOrder(order); fb.setupCharacterMap({ord(c):n for c,n in names.items()})
    fb.setupGlyf({".notdef":box(500,700),**{n:TTGlyphPen(None).glyph() if c==" " else box(chars[c],700 if c.isupper() else 500) for c,n in names.items()}})
    fb.setupHorizontalMetrics({".notdef":(500,50),**{n:(chars[c],0 if c==" " else 50) for c,n in names.items()}})
    fb.setupHorizontalHeader(ascent=1100,descent=-400)
    fb.setupNameTable({"familyName":"Boxes","styleName":style,"fullName":f"Boxes {style}","psName":f"Boxes-{style}","uniqueFontIdentifier":f"Boxes-{style}"},mac=False)
    fb.setupOS2(usWeightClass=weight,sTypoAscender=1100,sTypoDescender=-400,usWinAscent=1100,usWinDescent=400); fb.setupPost(keepGlyphNames=False)
    fb.addOpenTypeFeatures("languagesystem DFLT dflt; feature kern { pos u0041 u0056 -200; pos [u0061 u0062] [u0063 u0064] -100; } kern;")
    fb.font["head"].created=fb.font["head"].modified=0; fb.font.recalcTimestamp=False
    fb.save(path)
make("Regular",400,0,sys.argv[1]+"/Boxes-Regular.ttf"); make("Bold",700,100,sys.argv[1]+"/Boxes-Bold.ttf")
