import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from tools import ui_test


def capture_case(name):
    if not re.fullmatch(r"[a-zA-Z0-9-]+", name):
        raise ValueError("Expected a literal fixture capture name")
    owners = set()
    for path in (ui_test.ROOT / "UITests").glob("*.swift"):
        case = None
        for line in path.read_text().splitlines():
            method = re.match(r"^  (?:@MainActor )?func (\w+)\(", line)
            if method:
                case = method[1]
            if line == "  }":
                case = None
            if case and re.search(rf'\bcapture\("{name}",', line):
                owners.add(case)
    if len(owners) != 1 or not owners.issubset(ui_test.simulator_cases()):
        raise ValueError(f"Expected one selectable simulator test with a direct capture of {name!r}")
    return owners.pop()


def export(result, case, name):
    identifier = f"JukeboxUITests/{case}()"
    folder = ui_test.ROOT / ".build" / "captures"
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        subprocess.run([
            "xcrun", "xcresulttool", "export", "attachments", "--path", str(result),
            "--test-id", identifier, "--filter", f"{name}_*.png", "--output-path", temp,
        ], check=True, stdout=subprocess.DEVNULL)
        manifest = json.loads((Path(temp) / "manifest.json").read_text())
        files = [entry["exportedFileName"] for test in manifest if test["testIdentifier"] == identifier
                 for entry in test["attachments"] if entry["suggestedHumanReadableName"].startswith(name + "_")]
        if len(files) != 1 or not re.fullmatch(r"[a-fA-F0-9-]+\.png", files[0]):
            raise ValueError(f"Expected exactly one {name} PNG in {result}")
        output = folder / f"{name}-{files[0]}"
        (Path(temp) / files[0]).replace(output)
        return output


def main(arguments=None):
    parser = argparse.ArgumentParser(description="Find a named simulator capture in a local fixture test")
    parser.add_argument("name")
    parser.add_argument("--result", type=Path, help="Read an existing .xcresult without running tests")
    parser.add_argument("--simulator", help="iPhone simulator ID for a fresh test")
    parser.add_argument("--jobs", type=int, help="Xcode build tasks for a fresh test")
    args = parser.parse_args(arguments)
    if args.result and (args.simulator or args.jobs is not None):
        parser.error("--result cannot be combined with simulator or build options")
    if os.environ.get("GITHUB_ACTIONS") == "true":
        parser.error("Local fixture captures are disabled in CI")
    try:
        case = capture_case(args.name)
        if args.result:
            result = args.result.resolve(strict=True)
            print(f"Reading saved capture from {result} ({case})")
        else:
            options = [case]
            if args.simulator:
                options.extend(["--simulator", args.simulator])
            if args.jobs is not None:
                options.extend(["--jobs", str(args.jobs)])
            result = ui_test.main(options)
        print(export(result, case, args.name))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
