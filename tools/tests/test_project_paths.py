from pathlib import Path
import platform
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import project


class CompiledInputs(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        base = Path(directory.name).resolve()
        root = base / "private" / "tmp"
        self.alias = base / "tmp"
        self.alias.symlink_to(root, target_is_directory=True)
        self.checkout = root / "iOS checkout"
        self.source = self.checkout / "App/One File.swift"
        self.source.parent.mkdir(parents=True)
        self.source.touch()
        self.build = self.checkout / "DerivedData"
        target = self.build / "Build/Intermediates.noindex/Jukebox.build/Debug-iphonesimulator/Jukebox.build"
        self.listing = target / "Objects-normal" / platform.machine() / "Jukebox.SwiftFileList"
        self.listing.parent.mkdir(parents=True)
        self.generated = target / "DerivedSources/GeneratedAssetSymbols.swift"
        settings = patch.multiple(project, ROOT=self.checkout, TARGETS={"Jukebox": ("App",)},
                                  SYSTEM_ROOTS=(self.alias,))
        settings.start()
        self.addCleanup(settings.stop)

    def short(self, path):
        return self.alias / path.relative_to(self.alias.resolve())

    def check(self, *paths):
        self.listing.write_text("".join(str(p).replace(" ", "\\ ") + "\n" for p in paths))
        project.check_build(self.build)

    def test_build_accepts_the_same_files_under_a_system_directory_alias(self):
        self.check(self.source, self.generated)
        self.check(self.short(self.source), self.short(self.generated))
        self.check(self.short(self.source), self.generated)
        self.check(self.source, self.short(self.generated))

    def test_checkout_and_build_can_have_different_system_prefixes(self):
        base = self.alias.parent
        var = base / "var"
        private = base / "private/var"
        private.mkdir()
        var.symlink_to(private, target_is_directory=True)
        old = self.build
        self.build = old.rename(private / old.name)
        self.listing = self.build / self.listing.relative_to(old)
        generated = var / old.name / self.generated.relative_to(old)
        with patch.object(project, "SYSTEM_ROOTS", (self.alias, var)):
            self.check(self.short(self.source), generated)

    def test_alias_does_not_hide_missing_duplicate_or_other_files(self):
        short = self.short(self.source)
        for paths in [[], [self.source, short], [self.source, self.source.with_name(self.generated.name)],
                      [self.short(self.checkout) / "Other" / short.name], [short.parent / ".." / "App" / short.name]]:
            with self.subTest(paths=paths), self.assertRaisesRegex(ValueError, "source mismatch"):
                self.check(*paths)

    def test_linked_inputs_below_the_checkout_are_still_rejected(self):
        alias = self.source.with_name("Indirect.swift")
        alias.symlink_to(self.source)
        with self.assertRaisesRegex(ValueError, "Linked source path"):
            self.check(self.short(alias))

    def test_unrelated_alias_to_project_does_not_pass_as_a_system_alias(self):
        linked = self.alias.parent / "linked"
        linked.symlink_to(self.checkout, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "source mismatch"):
            self.check(linked / self.source.relative_to(self.checkout))
