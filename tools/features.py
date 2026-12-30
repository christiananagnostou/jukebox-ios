from collections import Counter
import json

from tools.project import ROOT


INVENTORY = ROOT / "docs/features.json"
GUIDE = ROOT / "docs/features.md"


def row(*cells):
    return "| " + " | ".join(cell.replace("|", r"\|").replace("\n", " ") for cell in cells) + " |"


def idea(feature, label):
    number = feature["id"]
    link = f'[{number} · {feature["title"]}](../{feature["sources"][0]})'
    test = f'[Test](../{feature["related_test"]["file"]})'
    return row(
        f'<a name="item{number}"></a>{link}<br>**{label}**',
        feature["capability"], feature["current"],
        f'{feature["gap"]} {feature["next_step"]} {test}',
    )


def replace_block(text, name, lines):
    start, end = f"<!-- features:{name} -->", f"<!-- /features:{name} -->"
    if text.count(start) != 1 or text.count(end) != 1 or text.index(start) > text.index(end):
        raise ValueError(f"Expected one pair of {name} markers in {GUIDE}")
    before, block = text.split(start)
    previous, after = block.split(end)
    if "<!-- features:" in previous:
        raise ValueError("Nested feature markers")
    return "\n\n".join([before + start, "\n".join(lines), end + after])


def render(text, data):
    labels = {key: key.replace("_", " ").capitalize() for key in data["statuses"]}
    groups = {area: {status: [] for status in labels} for area in data["area_order"]}
    counts = Counter()
    for feature in sorted(data["features"], key=lambda item: item["id"]):
        groups[feature["area"]][feature["status"]].append(feature)
        counts[feature["status"]] += 1

    index = [row("Area", *labels.values()), row(*(["---"] * (len(labels) + 1)))]
    tables = []
    for area, group in groups.items():
        cells = [f'[{area}](#{area.lower().replace(" ", "-")})']
        tables.extend([
            f"## {area}", "",
            row("Idea and status", "Jellyfin or other dependency", "Jukebox today", "Limit and next check"),
            row("---", "---", "---", "---"),
        ])
        for status, features in group.items():
            cells.append(", ".join(f'[{f["id"]}](#item{f["id"]})' for f in features) or "—")
            tables.extend(idea(f, labels[status]) for f in features)
        index.append(row(*cells))
        tables.append("")
    index.append(row(f'**All {len(data["features"])}**', *(f"**{counts[key]}**" for key in labels)))
    index.extend(["", " ".join(f"**{labels[key]}** · {value}" for key, value in data["statuses"].items())])
    text = replace_block(text, "index", index)
    return replace_block(text, "tables", tables[:-1])


if __name__ == "__main__":
    GUIDE.write_text(render(GUIDE.read_text(), json.loads(INVENTORY.read_text())))
