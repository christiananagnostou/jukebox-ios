import argparse
import base64
import io
import json
from pathlib import Path
from xml.etree import ElementTree
from zipfile import ZIP_STORED, ZipFile, ZipInfo

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ASSETS = ROOT / "App/Assets.xcassets"
GUIDE = HERE.parent / "Iconography"


def uri(data, mime):
    return "data:" + mime + ";base64," + base64.b64encode(data).decode("ascii")


def picture(path):
    if not path.stat().st_size:
        raise ValueError(f"Empty picture at {path}")
    types = {".webp": "webp", ".png": "png", ".jpg": "jpeg", ".svg": "svg+xml"}
    return uri(path.read_bytes(), "image/" + types[path.suffix])


def archive(files):
    buffer = io.BytesIO()
    with ZipFile(buffer, "w", ZIP_STORED) as bundle:
        for name, path in files.items():
            bundle.writestr(ZipInfo(name), path.read_bytes())
    return uri(buffer.getvalue(), "application/zip")


def icon_files(name):
    asset = "AppIcon" if name == "Jukebox" else "Icon" + name
    png = ASSETS / f"{asset}.appiconset/{asset}.png"
    svg = GUIDE / "Jukebox.svg" if name == "Jukebox" else HERE / f"vectors/{name}.svg"
    stops = ElementTree.parse(svg).find(".//*[@id='twins']")
    if stops is None or len(stops) < 3:
        raise ValueError(f"Missing record colors in {svg.name}")
    colors = [stop.attrib["stop-color"].upper() for stop in stops]
    return png, svg, colors[1:3]


def collect():
    data = json.loads((HERE / "catalog.json").read_text())
    icons = data["icons"]
    themes = data["themes"]
    if not themes or len(set(icons)) != len(icons) or len(set(themes)) != len(themes) or not set(themes) <= set(icons):
        raise ValueError("Each theme needs a unique name and a matching icon")
    files = [icon_files(name) for name in icons]
    data["pngs"] = [picture(png) for png, _, _ in files]
    data["vectors"] = [picture(svg) for _, svg, _ in files]
    field = b'<rect width="1024" height="1024" fill="url(#field)"/>'
    data["marks"] = []
    for _, svg, _ in files:
        content = svg.read_bytes()
        if content.count(field) != 1:
            raise ValueError(f"Expected one background in {svg.name}")
        data["marks"].append(uri(content.replace(field, b""), "image/svg+xml"))
    featured = data["featured"]
    sleeves = {album["art"] for album in data["records"]}
    if len(set(featured)) != 2 or len(featured) != 2 or not set(featured) <= sleeves:
        raise ValueError("Choose two different album covers from the catalog")
    data["discs"] = [colors for _, _, colors in files]
    data["fullset"] = archive({f"{name}.{path.suffix[1:]}": path
                               for name, (png, svg, _) in zip(icons, files) for path in (png, svg)})
    data["mark"] = picture(GUIDE / "Mark.svg")
    data["plates"] = [picture(GUIDE / name) for name in ("Signature.jpg", "Construction.png", "Color.jpg")]
    data["zip"] = archive({"Design/Iconography.md": HERE.parent / "Iconography.md",
                           **{"Design/Iconography/" + p.name: p for p in sorted(GUIDE.iterdir())
                              if p.suffix in (".jpg", ".png", ".svg")}})
    data["fields"] = [picture(HERE / f"fields/{name}.webp") for name in themes]
    data["sleeves"] = [picture(HERE / "art" / album["art"]) for album in data["records"]]
    if len(set(data["sleeves"])) != len(data["records"]):
        raise ValueError("Give each album its own artwork")
    data["fog"] = picture(HERE / "art/cover.webp")
    data["coast"] = picture(HERE / "art/headland.webp")

    def screen(name):
        return picture(HERE / f"screens/{name}.webp")

    data["screens"] = [[screen(name), screen(name + "-Listening")] for name in themes]
    data["readers"] = [screen("reader-" + mode) for mode in ("paper", "slate")]
    data["settings"] = [screen("settings-" + mode) for mode in ("paper", "slate")]
    return data


def build(target, preview):
    data = collect()
    data["preview"] = preview
    css = (HERE / "studio.css").read_text()
    for font in ("InterTight", "DMSans"):
        url = uri((HERE / f"type/{font}.woff2").read_bytes(), "font/woff2")
        css = css.replace(font + ".woff2", url)
    page = (HERE / "studio.html").read_text()
    script = "\n".join((HERE / name).read_text() for name in ("banner.js", "studio.js"))
    payload = json.dumps(data, ensure_ascii=False).replace("<", r"\u003c")
    page = page.replace("<!-- styles -->", f"<style>{css}</style>")
    page = page.replace("<!-- scripts -->", f"<script>const data = {payload};\n{script}</script>")
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(page)
    print(target.resolve().as_uri())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Build the offline Jukebox artwork studio.")
    parser.add_argument("--output", type=Path, default=ROOT / ".build/studio.html")
    parser.add_argument("--preview", help="Optional relative path to a separate local README preview")
    args = parser.parse_args()
    build(args.output, args.preview)
