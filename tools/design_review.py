import argparse
import fcntl
from html import escape
import json
import os
from pathlib import Path
import re
from string import Template
from tempfile import NamedTemporaryFile


ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "tools/review"
ICON = ROOT / "App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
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


def task_owner(folder, value):
    owner = owner_name(value)
    for page in folder.glob("*-tasks.html"):
        if page.is_symlink() or not page.is_file():
            continue
        match = re.search(rb'const storageKey = "jukebox\.([a-z][a-z0-9-]*)\.done";', page.read_bytes())
        if match and match[1].decode() != owner:
            raise ValueError(f"Keep {match[1].decode()} as owner or start a separate folder for {owner}")
    return owner


def build_number(value):
    if type(value) is not int or value < 1:
        raise ValueError("Use the positive integer build number")
    return value


def entries(items):
    if not isinstance(items, list):
        raise ValueError("Use a list of entries")
    for item in items:
        if not isinstance(item, dict):
            raise ValueError("Each entry must be an object")
        yield item


def named(items):
    seen = set()
    for item in entries(items):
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


def render(template, owner="", **fields):
    return Template((RESOURCES / template).read_text()).substitute(
        css=(RESOURCES / "review.css").read_text(), owner=owner,
        heading=owner.replace("-", " ").title(), **fields)


def task_page(template, owner=""):
    return render(template, owner, list_script=(RESOURCES / "list.js").read_text())


def task_rows(items):
    return [[key, title, note, STATES.index(item["state"])]
            for item, key, title, note in named(items)]


def existing_builds(folder):
    return {int(match[1]) for path in folder.glob("Build-*.html")
            if (match := re.fullmatch(r"Build-([1-9][0-9]*)\.html", path.name))
            and not path.is_symlink() and path.is_file() and path.stat().st_size}


def write_icon(folder):
    if not ICON.exists():
        raise ValueError("Update tools.design_review.ICON to the approved app mark")
    write(folder / "Jukebox.png", ICON.read_bytes())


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


def pairs(model, field):
    values = model.get(field, [])
    if not isinstance(values, list) or any(not isinstance(pair, list) or len(pair) != 2 for pair in values):
        raise ValueError(f"Use a list of label and description pairs for {field}")
    return [[text(label), text(description)] for label, description in values]


def notes(model):
    result = []
    for field, title in (("checks", "Try this on your phone"), ("choices", "Design choices")):
        rows = "".join(f"<dt>{escape(k)}</dt><dd>{escape(v)}</dd>" for k, v in pairs(model, field))
        if rows:
            result.append(f"<details><summary>{title}</summary><dl>{rows}</dl></details>")
    return "\n".join(result)


def initialize(folder, owner):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    initial = {"owner": task_owner(folder, owner), "tasks": [], "releases": [],
               "pages": [], "checks": [], "choices": []}
    with (folder / "review.json").open("x") as stream:
        json.dump(initial, stream, indent=2)


def build(folder, expected_owner=None):
    model = json.loads((folder / "review.json").read_text())
    owner = task_owner(folder, model["owner"])
    if expected_owner is not None and owner != expected_owner:
        raise ValueError(f"Expected {expected_owner} in {folder}/review.json")
    board = folder / f"{owner.capitalize()}-tasks.html"
    tasks = task_rows(model["tasks"])
    pages = list(named(model.get("pages", [])))
    existing = existing_builds(folder)
    if pages:
        number = build_number(model["build"])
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
    board_html = task_page("tasks.html", owner)
    write_icon(folder)
    if pages:
        write(folder / f"Build-{number}.html", review)
    write(board, board_html)
    latest = max(existing, default=0)
    write(folder / "Tasks.js", f"renderList({script_data(tasks)}, {latest});\n")
    return board, folder / f"Build-{latest}.html" if latest else None


def release_notes(folder, model):
    records = {}
    for item in entries(model.get("releases", [])):
        number = build_number(item["build"])
        if number in records:
            raise ValueError(f"Duplicate notes for build {number}")
        record = dict(title=text(item["title"]), note=text(item["note"]))
        if "source" in item:
            record["source"] = text(item["source"])
        for field in ("changes", "choices", "checks"):
            if field in item:
                record[field] = pairs(item, field)
        records[number] = record
    pages = list(named(model.get("pages", [])))
    if pages:
        number = build_number(model["build"])
        if number not in records:
            _, _, title, note = pages[0]
            records[number] = dict(title=title, note=note, source=text(model["source"]),
                                   changes=[[t, n] for _, _, t, n in pages[1:]],
                                   choices=pairs(model, "choices"), checks=pairs(model, "checks"))
    for number in existing_builds(folder):
        record = records.setdefault(number, dict(title="Visual review"))
        record["review"] = f"{folder.name}/Build-{number}.html"
    return [dict(build=number, **record) for number, record in records.items()]


def existing_studies(home, owner):
    for study in sorted(home.glob("*-study")):
        topic = re.fullmatch(r"([A-Za-z]+(?:-[A-Za-z]+)*)-study", study.name)
        if not topic or study.is_symlink() or not study.is_dir():
            continue
        page = study / "index.html"
        if not page.is_symlink() and page.is_file() and page.stat().st_size:
            yield dict(owner=owner, title=topic[1].replace("-", " "),
                       path=page.relative_to(home.parent).as_posix())


def board_data(folder):
    tasks, releases, studies = [], [], []
    for home in sorted(folder.iterdir()):
        if home.is_symlink() or not home.is_dir() or home.name.startswith("."):
            continue
        source = home / "review.json"
        try:
            if source.is_symlink():
                raise ValueError("Use a local file")
            if not source.exists():
                continue
            if not source.is_file():
                raise ValueError("Expected a regular file")
            model = json.loads(source.read_text())
            if not isinstance(model, dict) or owner_name(model["owner"]) != home.name:
                raise ValueError("Use the owner name as the folder name")
            if "tasks" not in model and "releases" not in model:
                raise ValueError("Include a tasks or releases list")
            label = home.name.replace("-", " ").title()
            studies.extend(existing_studies(home, label))
            for key, title, note, state in task_rows(model.get("tasks", [])):
                tasks.append([f"{home.name}.{key}", title, note, state, label])
            for record in release_notes(home, model):
                releases.append(dict(owner=label, **record))
        except (KeyError, OSError, ValueError, TypeError) as error:
            raise ValueError(f"{home.name}/review.json — {error}") from error
    releases.sort(key=lambda item: item["build"], reverse=True)
    return dict(tasks=tasks, releases=releases, studies=studies)


def shared_folder():
    folder = Path.home().resolve() / "Jukebox Reviews"
    if folder.is_symlink():
        raise ValueError(f"Use a regular folder at {folder}")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    shortcut = ROOT / ".reviews"
    try:
        shortcut.symlink_to(folder, target_is_directory=True)
    except FileExistsError:
        if not shortcut.is_symlink() or not shortcut.is_dir() or not shortcut.samefile(folder):
            raise ValueError(f"Existing {shortcut} is not a link to {folder}. Left it untouched.") from None
    return folder


def refresh_owner(folder, owner):
    owner = owner_name(owner)
    home = folder / owner
    source = home / "review.json"
    if home.is_symlink() or source.is_symlink() or (source.exists() and not source.is_file()):
        raise ValueError(f"Use a regular owner folder and review.json for {owner}")
    if not source.exists():
        if home.is_dir() and any(home.iterdir()):
            raise ValueError(f"Choose a new owner or restore {source}")
        initialize(home, owner)
    return build(home, expected_owner=owner)


def publish(folder, owner=None):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    directory = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        pages = refresh_owner(folder, owner) if owner is not None else ()
        data = board_data(folder)
        index = folder / "index.html"
        page = task_page("board.html")
        write_icon(folder)
        write(index, page)
        write(folder / "Board.js", f"renderBoard({script_data(data)});\n")
        return index, *pages
    finally:
        os.close(directory)


def build_board(folder):
    return publish(folder)[0]


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Build a local task list and offline visual reviews from review.json")
    parser.add_argument("folder", nargs="?", type=Path, help="Use a separate folder instead of the shared board")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--owner", help="Start or refresh one owner's list and the shared board")
    mode.add_argument("--board", action="store_true", help="Refresh the board in ~/Jukebox Reviews or the given folder")
    mode.add_argument("--init", metavar="NAME", help="Start a standalone list in the given folder")
    args = parser.parse_args(arguments)
    if args.folder is not None and args.owner is not None:
        parser.error("--owner uses the shared board. Omit the folder.")
    if args.init is not None and args.folder is None:
        parser.error("--init requires a folder. Use --owner NAME for the shared board.")
    try:
        folder = args.folder.resolve() if args.folder is not None else shared_folder()
        if args.owner is not None:
            paths = publish(folder, args.owner)
        elif args.folder is None or args.board:
            paths = [build_board(folder)]
        else:
            if args.init is not None:
                initialize(folder, args.init)
            paths = build(folder)
        for path in paths:
            if path:
                print(path.as_uri())
    except (KeyError, OSError, ValueError, TypeError) as error:
        parser.error(f"Check review.json and its local media. {error}")


if __name__ == "__main__":
    main()
