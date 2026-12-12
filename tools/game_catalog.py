import argparse
import json
import os
import stat
from pathlib import Path

FORMATS = {"iso", "chd", "cso", "rvz", "gcm", "pbp", "cue", "m3u"}


def catalog(directory):
    if directory.is_symlink() or not directory.is_dir():
        raise ValueError("Choose a directory")
    games = []
    for root, children, files in os.walk(directory, followlinks=False):
        children[:] = sorted(child for child in children if not child.startswith("."))
        for filename in sorted(files):
            path = Path(root) / filename
            extension = path.suffix[1:].lower()
            if filename.startswith(".") or extension not in FORMATS:
                continue
            attributes = path.lstat()
            if not stat.S_ISREG(attributes.st_mode):
                continue
            games.append({
                "title": path.stem,
                "system": path.parent.name if path.parent != directory else "",
                "format": extension,
                "bytes": attributes.st_size,
            })
            if len(games) > 5000:
                raise ValueError("Choose a smaller folder (5,000 games maximum)")
    if not games:
        raise ValueError("No supported disc images found")
    data = json.dumps({"version": 1, "games": games}, ensure_ascii=False, separators=(",", ":"))
    if len(data.encode("utf-8")) >= 2 * 1024 * 1024:
        raise ValueError("Catalog exceeds 2 MiB")
    return data


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Print a Jukebox game catalog as JSON. No game data is read.")
    parser.add_argument("directory", type=Path)
    print(catalog(parser.parse_args().directory))
