"""フォントを選ぶ画面の見本を書き出す。見本に使う文字だけを抜き出した、小さなフォントにする。
  python tools/font-samples.py
本体は server/assets/fonts に置き、アプリは選ばれたものだけを受け取る
"""
import pathlib, re
from fontTools import subset
from fontTools.ttLib import TTFont

root = pathlib.Path(__file__).parent.parent
source, target = root / "server/assets/fonts", root / "Talku/Fonts"
look = (root / "Talku/Model/Look.swift").read_text("utf-8")
text = "".join(re.findall(r'case \.\w+: "([^"]+)"', look[look.index("enum AppFont"):look.index("enum Look") if "enum Look" in look else None]))
text += re.search(r'static let sample = "([^"]+)"', look)[1]
for old in target.glob("Sample-*"): old.unlink()
for path in sorted([*source.glob("*.ttf"), *source.glob("*.otf")]):
    if "-Bold" in path.name: continue
    font, options = TTFont(path), subset.Options()
    options.name_IDs, options.hinting, options.notdef_outline = ["*"], False, True
    worker = subset.Subsetter(options)
    worker.populate(text=text)
    worker.subset(font)
    # 本体を入れたあとも取り違えないように、名前を変えておく
    name = f"Sample-{path.stem}"
    for record in font["name"].names:
        if record.nameID in (1, 4, 6, 16): record.string = name
    if "CFF " in font: font["CFF "].cff.fontNames = [name]
    font.save(target / f"{name}{path.suffix}")
    print(name, (target / f"{name}{path.suffix}").stat().st_size)
