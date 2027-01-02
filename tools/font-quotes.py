"""行の先頭の「“」が、iOSで見えなくなるフォントを直す。全角の幅の中で右に寄せてある「“」を、半角の幅にする。
iOSは英字の隣で半角用の字（hwid）に替えるので、その字が空なら、同じ形を入れる
  python tools/font-quotes.py フォント      (CFF形式のフォントを、その場で直す)
"""
import sys
from fontTools.pens.boundsPen import BoundsPen
from fontTools.ttLib import TTFont

path = sys.argv[1]
font = TTFont(path)
em, top = font["head"].unitsPerEm, font["CFF "].cff.topDictIndex[0]
for mark, shift in (("“", -em // 2), ("”", 0)):
    name = font.getBestCmap()[ord(mark)]
    width, left = font["hmtx"][name]
    if width != em:
        continue
    glyph = top.CharStrings[name]
    glyph.decompile()
    start = glyph.program.index("rmoveto")
    assert start == 2, glyph.program[:4]
    glyph.program[0] += shift
    glyph.program.insert(0, em // 2 - glyph.private.nominalWidthX)
    font["hmtx"][name] = (em // 2, left + shift)
half = {}
for lookup in font["GSUB"].table.LookupList.Lookup if "GSUB" in font else []:
    for table in lookup.SubTable:
        half.update({a: b for a, b in getattr(table, "mapping", {}).items() if font["hmtx"][b][0] == em // 2})
for mark in "“”‘’":
    name = font.getBestCmap().get(ord(mark))
    other = half.get(name)
    if not other or font["hmtx"][name][0] != em // 2:
        continue
    source, target = top.CharStrings[name], top.CharStrings[other]
    source.decompile()
    target.decompile()
    if "rmoveto" in target.program:
        continue
    assert not any(op in source.program for op in ("callsubr", "callgsubr"))
    start = source.program.index("rmoveto") - 2
    target.program = [em // 2 - target.private.nominalWidthX, *source.program[start:]]
    font["hmtx"][other] = font["hmtx"][name]
    print(mark, name, "->", other)
# ほかの字も、空の字には替わらないようにする
glyphs, removed = font.getGlyphSet(), 0
def is_empty(name):
    pen = BoundsPen(glyphs)
    glyphs[name].draw(pen)
    return pen.bounds is None
for lookup in font["GSUB"].table.LookupList.Lookup if "GSUB" in font else []:
    for table in lookup.SubTable:
        for a, b in list(getattr(table, "mapping", {}).items()):
            if is_empty(b) and not is_empty(a):
                del table.mapping[a]
                removed += 1
print("removed", removed)
font.save(path)
