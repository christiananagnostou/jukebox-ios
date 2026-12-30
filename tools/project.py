import json
from pathlib import Path
import platform
import subprocess


ROOT = Path(__file__).resolve().parent.parent
SYSTEM_ROOTS = (Path("/tmp"), Path("/var"))
TARGETS = {
    "Jukebox": ("App", "Sources/JukeboxCore"),
    "JukeboxUITests": ("UITests",),
    "JukeboxAppTests": ("AppTests",),
}


def safe_path(root, name):
    path = Path(name)
    if path.is_absolute() or ".." in path.parts or str(path) != name:
        raise ValueError("Source path escapes the repository")
    current = Path(root)
    for part in ("", *path.parts):
        current = current / part
        if current.is_symlink():
            raise ValueError(f"Linked source path: {current}")
    if not current.exists():
        raise ValueError(f"Missing path: {current}")
    return current


def project():
    path = safe_path(ROOT, "Jukebox.xcodeproj/project.pbxproj")
    return json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "--", path]))


def sources(target):
    for folder in TARGETS[target]:
        for path in safe_path(ROOT, folder).rglob("*"):
            if path.is_symlink():
                raise ValueError(f"Linked source path: {path}")
            if path.is_dir() or path.name == ".DS_Store":
                continue
            if not path.is_file():
                raise ValueError(f"Expected a regular file: {path}")
            if path.suffix == ".swift":
                yield path
            elif path != ROOT / "App/Info.plist" and ROOT / "App/Assets.xcassets" not in path.parents:
                raise ValueError(f"Unexpected resource in a synchronized source folder: {path}")


def check_groups(data):
    objects = data["objects"]
    targets = [objects[key] for key in objects[data["rootObject"]]["targets"]]
    for name, roots in TARGETS.items():
        target, = [t for t in targets if t["name"] == name and t["isa"] == "PBXNativeTarget"]
        groups = [objects[key] for key in target["fileSystemSynchronizedGroups"]]
        if (sorted(g["path"] for g in groups) != sorted(roots)
                or any(g["isa"] != "PBXFileSystemSynchronizedRootGroup" for g in groups)):
            raise ValueError(f"Wrong synchronized folders for {name}")
        phase, = [objects[key] for key in target["buildPhases"] if objects[key]["isa"] == "PBXSourcesBuildPhase"]
        if phase["files"]:
            raise ValueError(f"Unexpected manual source membership in {name}")
        for group in groups:
            exceptions = [objects[key] for key in group.get("exceptions", [])]
            skipped = [path for entry in exceptions for path in entry["membershipExceptions"]]
            if skipped != (["Info.plist"] if group["path"] == "App" else []):
                raise ValueError(f"Unexpected exclusions in {group['path']}")


def check_inputs(target, paths):
    expected = set(sources(target))
    actual = set(paths)
    if not expected or len(actual) != len(paths) or actual != expected:
        raise ValueError(f"{target} source mismatch: missing={expected-actual}, extra={actual-expected}, "
                         f"duplicates={len(paths)-len(actual)}")
    print(f"{target} compiled all {len(expected)} authored sources exactly once")


def check_build(derived):
    aliases = {root: root.resolve() for root in SYSTEM_ROOTS if root.is_symlink()}

    def input_path(line):
        path = Path(line.replace("\\ ", " "))
        for alias, destination in aliases.items():
            if path.is_relative_to(alias):
                return destination / path.relative_to(alias)
        return path

    base = derived.resolve() / "Build/Intermediates.noindex/Jukebox.build/Debug-iphonesimulator"
    for name in TARGETS.keys() - {"JukeboxAppTests"}:
        target = base / f"{name}.build"
        generated = target / "DerivedSources/GeneratedAssetSymbols.swift"
        folder = target / "Objects-normal" / platform.machine()
        lines = (folder / f"{name}.SwiftFileList").read_text().splitlines()
        paths = [input_path(line) for line in lines]
        check_inputs(name, [path for path in paths if path != generated])


if __name__ == "__main__":
    for name in TARGETS:
        print(f"{name} sources: {len(list(sources(name)))}")
    if platform.system() == "Darwin":
        check_groups(project())
