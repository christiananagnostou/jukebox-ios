import argparse
import base64
import io
import json
from html import escape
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


def archive(files, mime="application/zip"):
    buffer = io.BytesIO()
    with ZipFile(buffer, "w", ZIP_STORED) as bundle:
        for name, source in files.items():
            bundle.writestr(ZipInfo(name), source.read_bytes() if isinstance(source, Path) else source)
    return uri(buffer.getvalue(), mime)


def xhtml(title, body):
    return f"""<html xmlns="http://www.w3.org/1999/xhtml"
    xmlns:epub="http://www.idpf.org/2007/ops" lang="en" xml:lang="en">
    <head><title>{escape(title)}</title>
    <style>img {{ width: 100%; height: auto }} p {{ line-height: 1.45 }}</style></head>
    <body>{body}</body></html>"""


def illustrated_book(book, jacket, landscape):
    files = {
        "mimetype": "application/epub+zip",
        "META-INF/container.xml": """<container version="1.0"
            xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/>
            </rootfiles></container>""",
        "cover.webp": jacket.read_bytes(),
        "landscape.webp": landscape.read_bytes(),
    }
    contents, items, spine = [], [], []
    for n, chapter in enumerate(book["chapters"], 1):
        name = chapter["name"]
        paragraphs = [f"<p>{escape(p)}</p>" for p in chapter["paragraphs"]]
        if n == 1:
            paragraphs.insert(1, f'<img src="landscape.webp" alt="{escape(book["illustration"])}"/>')
        files[f"{n}.xhtml"] = xhtml(name, f"<h1>{escape(name)}</h1>" + "".join(paragraphs))
        contents.append(f'<li><a href="{n}.xhtml">{escape(name)}</a></li>')
        items.append(f'<item id="c{n}" href="{n}.xhtml" media-type="application/xhtml+xml"/>')
        spine.append(f'<itemref idref="c{n}"/>')

    files["nav.xhtml"] = xhtml(book["title"], f'<nav epub:type="toc"><h1>{escape(book["title"])}</h1>'
                                               f'<ol>{"".join(contents)}</ol></nav>')
    creators = "".join(f"<dc:creator>{escape(name)}</dc:creator>" for name in book["authors"])
    files["book.opf"] = f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
    <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
      <dc:identifier id="id">urn:uuid:{escape(book["id"])}</dc:identifier>
      <dc:title>{escape(book["title"])}</dc:title>{creators}
      <dc:language>en</dc:language><meta property="dcterms:modified">{escape(book["modified"])}</meta>
    </metadata>
    <manifest>
      <item id="cover" href="cover.webp" media-type="image/webp" properties="cover-image"/>
      <item id="art" href="landscape.webp" media-type="image/webp"/>
      <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
      {"".join(items)}
    </manifest><spine>{"".join(spine)}</spine></package>"""
    return archive(files, "application/epub+zip")


def icon_files(name):
    asset = "AppIcon" if name == "Jukebox" else "Icon" + name
    png = ASSETS / f"{asset}.appiconset/{asset}.png"
    svg = GUIDE / "Jukebox.svg" if name == "Jukebox" else HERE / f"vectors/{name}.svg"
    stops = ElementTree.parse(svg).find(".//*[@id='twins']")
    if stops is None or len(stops) < 3:
        raise ValueError(f"Missing record colors in {svg.name}")
    colors = [stop.attrib["stop-color"].upper() for stop in stops]
    return png, svg, colors[1:3]


def artist_photos(records, portraits):
    artists = {album["artist"] for album in records}
    artists.update(album["featuredArtist"] for album in records if "featuredArtist" in album)
    if not artists or not all(name.strip() for name in artists) or artists != portraits.keys():
        raise ValueError("Give each credited artist a matching portrait")
    photos = {name: picture(HERE / "art" / filename) for name, filename in portraits.items()}
    if len(set(photos.values())) != len(artists):
        raise ValueError("Give each artist a distinct portrait")
    return photos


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
    data["discs"] = [colors for _, _, colors in files]
    data["fullset"] = archive({f"{name}.{path.suffix[1:]}": path
                               for name, (png, svg, _) in zip(icons, files) for path in (png, svg)})
    data["mark"] = picture(GUIDE / "Mark.svg")
    data["plates"] = [picture(GUIDE / name) for name in ("Signature.jpg", "Construction.png", "Color.jpg")]
    data["zip"] = archive({"Design/Iconography.md": HERE.parent / "Iconography.md",
                           **{"Design/Iconography/" + p.name: p for p in sorted(GUIDE.iterdir())
                              if p.suffix in (".jpg", ".png", ".svg")}})
    data["fields"] = [picture(HERE / f"fields/{name}.webp") for name in themes]
    data["portraits"] = artist_photos(data["records"], data["portraits"])
    data["sleeves"] = [picture(HERE / "art" / album["art"]) for album in data["records"]]
    if len(set(data["sleeves"])) != len(data["records"]):
        raise ValueError("Give each album its own artwork")
    jacket = HERE / "art/cover.webp"
    landscape = HERE / "art/headland.webp"
    data["jacket"] = picture(jacket)
    data["coast"] = picture(landscape)
    data["epub"] = illustrated_book(data["book"], jacket, landscape)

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
