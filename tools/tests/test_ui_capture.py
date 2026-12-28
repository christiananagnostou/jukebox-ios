import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools.ui_capture import capture_case, export, main


class CaptureTests(unittest.TestCase):
    case = "testBooksHomeReservesTheReaderAndAudioRow"

    def test_resolves_direct_calls_and_rejects_helpers_special_and_ambiguous_captures(self):
        self.assertEqual(capture_case("book-home-loading"), self.case)
        self.assertEqual(capture_case("movie-detail"), "testMovieStartsAndReturnsToMusic")
        for name in ("no-such-capture", "media-menu", "tablet-player", "photo*", "../file"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                capture_case(name)
        with TemporaryDirectory() as root, patch("tools.ui_test.ROOT", Path(root)):
            folder = Path(root) / "UITests"
            folder.mkdir()
            (folder / "Tests.swift").write_text(''.join(
                f'  func test{i}() {{\n    capture("both", app: app)\n  }}\n' for i in range(2)))
            with self.assertRaises(ValueError):
                capture_case("both")

    @patch.dict(os.environ, GITHUB_ACTIONS="false")
    def test_fresh_capture_exports_only_the_verified_bundle_returned_through_the_shared_slot(self):
        result = Path("Checks-fresh.xcresult")
        case = {"nodeType": "Test Case", "name": self.case, "result": "Passed"}
        with patch("tools.ui_test.check_simulator"), patch("tools.ui_test.native_slot") as slot, \
                patch("tools.ui_test.destination", return_value="phone"), \
                patch("tools.ui_test.xcode", return_value=result) as launch, patch("subprocess.run"), \
                patch("tools.ui_test.output", side_effect=[{"devices": {}}, [], {"devices": {}}, [case]]), \
                patch("tools.ui_capture.export") as extract, patch("builtins.print"):
            with self.assertRaisesRegex(RuntimeError, "Missing"):
                main(["book-home-loading"])
            extract.assert_not_called()
            main(["book-home-loading"])
            self.assertEqual(slot.return_value.__enter__.call_count, 2)
            command = launch.call_args.args[0]
            self.assertEqual(command[command.index("-jobs") + 1], "1")
            self.assertEqual([arg for arg in command if arg.startswith("-only-testing:")],
                             [f"-only-testing:JukeboxUITests/JukeboxUITests/{self.case}"])
            extract.assert_called_once_with(result, self.case, "book-home-loading")

    @patch.dict(os.environ, GITHUB_ACTIONS="false")
    def test_new_run_verifies_one_case_and_saved_result_never_launches(self):
        with TemporaryDirectory() as temp, patch("tools.ui_capture.ui_test.main") as run, \
                patch("tools.ui_capture.export") as extract, patch("builtins.print"):
            main(["book-home-loading", "--jobs", "1"])
            run.assert_called_once_with([self.case, "--jobs", "1"])
            extract.assert_called_once_with(run.return_value, self.case, "book-home-loading")
            run.reset_mock()
            main(["book-home-loading", "--result", temp])
            run.assert_not_called()
            extract.assert_called_with(Path(temp).resolve(), self.case, "book-home-loading")

    def test_limits_export_to_exact_test_and_capture_and_fails_on_missing_or_duplicate_png(self):
        with TemporaryDirectory() as root, patch("tools.ui_test.ROOT", Path(root)):
            def write(args, **kwargs):
                folder = Path(args[args.index("--output-path") + 1])
                self.assertEqual(args[args.index("--filter") + 1], "photo-grid_*.png")
                identifier = args[args.index("--test-id") + 1]
                self.assertEqual(identifier, "JukeboxUITests/testExample()")
                (folder / "ABCD.png").write_bytes(b"fixture")
                entry = {"exportedFileName": "ABCD.png", "suggestedHumanReadableName": "photo-grid_0_ABCD.png"}
                (folder / "manifest.json").write_text(json.dumps([
                    {"testIdentifier": identifier, "attachments": [entry] * count}
                ]))

            with patch("subprocess.run", side_effect=write):
                for count in (0, 2):
                    with self.assertRaises(ValueError):
                        export("run.xcresult", "testExample", "photo-grid")
                count = 1
                image = export("run.xcresult", "testExample", "photo-grid")
                self.assertEqual(image.read_bytes(), b"fixture")
                self.assertEqual(list(image.parent.iterdir()), [image])
