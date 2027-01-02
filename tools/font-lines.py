"""フォントに書かれた「1行の上端と下端」を直す。狭すぎると、入力欄で j や q の下が切れる。
  python tools/font-lines.py 元のフォント 書き出す先 上 下      (文字の大きさを1とした割合。例: 1.0 0.285)
"""
import sys
from fontTools.ttLib import TTFont

source, target, up, down = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4])
font = TTFont(source)
em, line, os2 = font["head"].unitsPerEm, font["hhea"], font["OS/2"]
line.ascent, line.descent, line.lineGap = round(em * up), -round(em * down), 0
os2.sTypoAscender, os2.sTypoDescender, os2.sTypoLineGap = line.ascent, line.descent, 0
os2.usWinAscent, os2.usWinDescent = max(os2.usWinAscent, line.ascent), max(os2.usWinDescent, -line.descent)
font.save(target)
