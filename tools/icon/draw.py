"""アプリアイコンを書き出す。左右から来た2本の曲線が、交わって1つの「T」になる形。

python tools/icon/draw.py  →  light / dark / tinted と、1色の white / black の SVG
"""
import pathlib

here = pathlib.Path(__file__).parent
path = 'M206 340 C300 280 430 274 510 340 C570 390 588 468 588 558 V742'
head = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">'
mirror = '<g transform="translate(1024 0) scale(-1 1)">{}</g>'


def line(color, width=124, cap='round'):
    return f'<path d="{path}" fill="none" stroke="{color}" stroke-width="{width}" stroke-linecap="{cap}"/>'


def icon(back, front, behind):
    return f'{head}<rect width="1024" height="1024" fill="{back}"/>{mirror.format(line(behind))}{line(back, 180, "butt")}{line(front)}</svg>\n'


def mark(color):
    """背景のない1色版。重なりのすき間は透ける"""
    mask = f'<mask id="gap" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><rect width="1024" height="1024" fill="#fff"/>{line("#000", 180, "butt")}</mask>'
    return f'{head}{mask}<g mask="url(#gap)">{mirror.format(line(color))}</g>{line(color)}</svg>\n'


for name, text in {
    'light': icon('#2f7b5f', '#ffffff', '#9fd4bd'),
    'dark': icon('#0c1713', '#f2f8f5', '#4fa887'),
    'tinted': icon('#000000', '#ffffff', '#8a8a8a'),
    'white': mark('#ffffff'),
    'black': mark('#000000'),
}.items():
    (here / f'{name}.svg').write_text(text, encoding='utf-8', newline='\n')
