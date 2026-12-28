import argparse
from html import escape
import json
from pathlib import Path
import re
from string import Template
from tempfile import NamedTemporaryFile


RESOURCES = Path(__file__).parent / "review"
ICON = RESOURCES.parents[1] / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
STATES = ("next", "doing", "done")


def text(value):
    if not isinstance(value, str) or not value.strip():
        raise ValueError("Expected nonempty text")
    return value.strip()


def owner_name(value):
    value = text(value)
    if not re.fullmatch(r"[a-z][a-z0-9-]*", value):
        raise ValueError("Choose a lower-case owner name without spaces")
    return value


def named(items):
    if not isinstance(items, list):
        raise ValueError("Use a list of entries")
    seen = set()
    for item in items:
        key = text(item["id"])
        if not re.fullmatch("[a-z0-9-]+", key) or key in seen:
            raise ValueError(f"Use a unique lowercase ID for {key!r}")
        seen.add(key)
        yield item, key, text(item["title"]), text(item["note"])


def script_data(value):
    return json.dumps(value).replace("<", r"\u003c")


def write(path, content):
    with NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        temp.write(content.encode() if isinstance(content, str) else content)
    Path(temp.name).replace(path)


def render(template, owner, **fields):
    return Template((RESOURCES / template).read_text()).substitute(
        css=(RESOURCES / "review.css").read_text(), owner=owner,
        heading=owner.replace("-", " ").title(), **fields)


def media(folder, pair):
    if not isinstance(pair, list) or len(pair) != 2:
        raise ValueError("Use a filename and caption pair")
    filename, caption = pair
    if not re.fullmatch(r"[a-zA-Z0-9_-]+\.(png|jpe?g|mp4)", text(filename)):
        raise ValueError("Use a local PNG, JPEG or MP4 filename")
    filename = text(filename)
    source = folder / filename
    if source.is_symlink() or not source.is_file() or not source.stat().st_size:
        raise ValueError(f"Missing or empty fixture capture {filename}")
    return filename, text(caption)


def notes(model):
    result = []
    for field, title in (("checks", "Try this on your phone"), ("choices", "Design choices")):
        rows = "".join(f"<dt>{escape(text(k))}</dt><dd>{escape(text(v))}</dd>"
                       for k, v in model.get(field, []))
        if rows:
            result.append(f"<details><summary>{title}</summary><dl>{rows}</dl></details>")
    return "\n".join(result)


def build(folder):
    model = json.loads((folder / "review.json").read_text())
    owner = owner_name(model["owner"])
    board = folder / f"{owner.capitalize()}-tasks.html"
    tasks = [[key, title, note, STATES.index(item["state"])]
             for item, key, title, note in named(model["tasks"])]
    pages = list(named(model.get("pages", [])))
    existing = {int(match[1]) for path in folder.glob("Build-*.html")
                if path.is_file() and not path.is_symlink()
                and (match := re.fullmatch(r"Build-([1-9][0-9]*)\.html", path.name))}
    if pages:
        number = model["build"]
        if type(number) is not int or number < 1:
            raise ValueError("Use the positive integer build number")
        comparisons = []
        for item, key, title, note in pages:
            images = [media(folder, pair) for pair in item["media"]]
            if not 1 <= len(images) <= 2:
                raise ValueError("Each comparison needs one or two captures")
            comparisons.append(dict(id=key, title=title, note=note, media=images))
        archive = "".join(f'<a href="Build-{n}.html">Build {n}</a>'
                          for n in sorted(existing, reverse=True) if n < number)
        if archive:
            archive = f'<details><summary>Earlier builds</summary><nav>{archive}</nav></details>'
        review = render("build.html", owner, board=board.name, number=number, archive=archive,
                        pages=script_data(comparisons), details=notes(model),
                        source=escape(text(model["source"])))
        existing.add(number)
    board_html = render("tasks.html", owner)
    if ICON.exists():
        write(folder / "Jukebox.png", ICON.read_bytes())
    else:
        raise ValueError("Update tools.design_review.ICON to the approved app mark")
    if pages:
        write(folder / f"Build-{number}.html", review)
    write(board, board_html)
    latest = max(existing, default=0)
    write(folder / "Tasks.js", f"renderList({script_data(tasks)}, {latest});\n")
    return board, folder / f"Build-{latest}.html" if latest else None


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Build a local task list and offline visual reviews from review.json")
    parser.add_argument("folder", type=Path)
    parser.add_argument("--init", metavar="OWNER", help="Start a local list without overwriting one")
    args = parser.parse_args(arguments)
    folder = args.folder.resolve()
    try:
        if args.init:
            folder.mkdir(parents=True, exist_ok=True)
            initial = {"owner": owner_name(args.init), "tasks": [], "pages": [], "checks": [], "choices": []}
            with (folder / "review.json").open("x") as stream:
                json.dump(initial, stream, indent=2)
        for path in build(folder):
            if path:
                print(path.as_uri())
    except (KeyError, OSError, ValueError, TypeError) as error:
        parser.error(f"Check review.json and its local media. {error}")


if __name__ == "__main__":
    main()
