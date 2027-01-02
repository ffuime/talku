"""行の先頭の「“」が、iOSで見えなくなるフォントを直す。全角の幅の中で右に寄せてある「“」を、半角の幅にする
  python tools/font-quotes.py フォント      (CFF形式のフォントを、その場で直す)
"""
import sys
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
font.save(path)
