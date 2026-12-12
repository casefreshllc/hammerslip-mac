"""Draws the same labels with the Python version's label.py and puts them next to the Swift
version's, so the build can check they match.

    python3 compare_labels.py CASES.json PYTHON_REPO SWIFT_PNGS OUT_DIR

Writes OUT_DIR/py_<name>.png, OUT_DIR/compare_<name>.png (Python | Swift | difference) and
OUT_DIR/compare.json, and prints one line per label: how much of the ink differs.
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw

cases_path, py_repo, swift_dir, out_dir = (Path(a) for a in sys.argv[1:5])
sys.path.insert(0, str(py_repo))
import label  # noqa: E402  (the Python version's own code)
import labelsizes  # noqa: E402

out_dir.mkdir(parents=True, exist_ok=True)
results = {}
for c in json.loads(cases_path.read_text()):
    name = c["name"]
    cfg = {"label": {"width_px": 696, "height_px": 271, "font_bold": None, "font_regular": None,
                     "show_at_sign": c.get("show_at_sign", True), "second_line": "",
                     "show_time": False, "footer_text": ""}}
    size = labelsizes.get(c.get("size", "29x62mm")).pixels(portrait=c.get("portrait", False))
    py = label.render_label(c["username"], cfg, item=c.get("item", ""), giveaway=c.get("giveaway", False),
                            footer=c.get("footer", ""), size=size).convert("L")
    py.save(out_dir / f"py_{name}.png")
    sw_path = swift_dir / f"swift_{name}.png"
    if not sw_path.exists():
        results[name] = {"error": "no Swift image"}
        continue
    sw = Image.open(sw_path).convert("L")
    if sw.size != py.size:
        results[name] = {"error": f"size {sw.size} vs {py.size}"}
        continue
    diff = ImageChops.difference(py, sw)
    py_ink = sum(1 for p in py.getdata() if p < 128)
    sw_ink = sum(1 for p in sw.getdata() if p < 128)
    differ = sum(1 for p in diff.getdata() if p > 128)
    pb, sb = ImageChops.invert(py).getbbox(), ImageChops.invert(sw).getbbox()
    results[name] = {"size": list(py.size), "python_ink": py_ink, "swift_ink": sw_ink,
                     "differing_pixels_pct_of_ink": round(100 * differ / max(1, py_ink), 1),
                     "python_box": pb, "swift_box": sb}
    w, h = py.size
    sheet = Image.new("L", (w * 3 + 40, h + 40), 200)
    d = ImageDraw.Draw(sheet)
    for i, (img, title) in enumerate([(py, "Python"), (sw, "Swift"), (ImageChops.invert(diff), "difference")]):
        sheet.paste(img, (10 + i * (w + 10), 30))
        d.text((10 + i * (w + 10), 8), title, fill=0)
    sheet.save(out_dir / f"compare_{name}.png")

(out_dir / "compare.json").write_text(json.dumps(results, indent=1))
for name, r in results.items():
    print(name, r)
