import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import call, patch
from uuid import uuid4

from tools.ui_test import (
    CI_SUITES, ROOT, SPECIAL, SUITES, destination, diagnostic, diagnostic_lines, main, selected_tests, verify, xcode,
)
from tools.ui_ci import changes, groups, plan
from tools.project import check_build, check_inputs, sources


class NativeWorkflowTests(unittest.TestCase):
    ready = {"pull_request": {"base": {"sha": "base"}, "draft": False}}

    def test_shared_or_unrecognized_changes_run_all_groups_even_with_tool_edits(self):
        for path in ("App/Home.swift", "Sources/JukeboxCore/Playback.swift", "Package.swift",
                     "Jukebox.xcodeproj/project.pbxproj", "Tests/JukeboxCoreTests/Fixtures/media",
                     "tools/prepare.py", "UITests/JukeboxUITests.swift", "App/JukeboxApp.swift",
                     "UITests/PlayerTests.swift.old", "unknown"):
            with self.subTest(path=path), patch("tools.ui_ci.changes", return_value=["tools/ui_test.py", path]):
                self.assertEqual(groups(self.ready), list(CI_SUITES))

    def test_only_one_known_area_runs_inline_and_mixed_changes_run_in_full(self):
        for suite, paths in {
            "accounts": ["App/Acceptance/QuickConnectFixtureHTTP.swift", "UITests/AccountTests.swift"],
            "catalog": ["App/Features/Library/Timeline.swift", "UITests/LibraryTests.swift"],
            "media": ["Sources/JukeboxCore/Media/Book.swift", "UITests/MediaTests.swift"],
            "playback": ["App/Features/Player/Player.swift", "UITests/QueueAndLyricsTests.swift",
                         "tools/session_check.py"],
            "launch": ["App/Features/Dashboard/Home.swift", "UITests/HomeTests.swift"],
        }.items():
            with self.subTest(suite=suite), patch("tools.ui_ci.changes", return_value=paths + ["README.md"]):
                self.assertEqual(plan(groups(self.ready)), [suite])
                self.assertTrue(set(selected_tests([suite])).issubset(selected_tests(CI_SUITES)))
        self.assertIn("testPasswordSignInWithKeyboardNextAndGo", selected_tests(["accounts"]))
        self.assertIn("testPairMacRecoversFromRevocationAtLargeType", selected_tests(["accounts"]))
        self.assertIn("testPlayHereMovesTheSameSongInBothDirections", selected_tests(["accounts"]))
        with patch("tools.ui_ci.changes", return_value=["UITests/AccountTests.swift", "UITests/MediaTests.swift"]):
            self.assertEqual(plan(groups(self.ready)), list(CI_SUITES))
        self.assertEqual(plan([]), ["build"])

    def test_weekly_checks_extend_the_pr_suites_with_invented_data(self):
        extra = selected_tests(groups({"schedule": "23 9 * * 2"}))
        self.assertGreaterEqual(len(set(extra) - set(selected_tests(CI_SUITES))), 7)
        self.assertFalse(set(extra) & SPECIAL)

    def test_draft_and_tooling_only_build_both_targets_and_manual_runs_validate_names(self):
        self.assertEqual(groups({"pull_request": {"draft": True}}), [])
        tools = ["tools/ui_test.py", "tools/local.py", "tools/project.py", "tools/tests/x.py", "README.md"]
        with patch("tools.ui_ci.changes", return_value=tools):
            self.assertEqual(groups(self.ready), [])
        self.assertEqual(groups({"inputs": {"check": ""}}), list(CI_SUITES))
        for name in ("player", SUITES["opening"][0]):
            self.assertEqual(groups({"inputs": {"check": name}}), [name])
        for invalid in ("--list", *SPECIAL):
            with self.assertRaises(ValueError):
                groups({"inputs": {"check": invalid}})

    def test_compare_the_merge_tree_with_the_base_and_fall_back_to_full(self):
        with patch("subprocess.run") as run:
            run.return_value.returncode = 0
            run.return_value.stdout = b"UITests/A.swift\0App/Old name.swift\0"
            self.assertEqual(changes("base"), ["UITests/A.swift", "App/Old name.swift"])
            self.assertEqual(run.call_args.args[0][-3:], ["base", "HEAD", "--"])
            run.return_value.returncode = 128
            with patch("builtins.print"):
                self.assertEqual(groups(self.ready), list(CI_SUITES))
            self.assertEqual(changes(None), [])


class SimulatorTests(unittest.TestCase):
    def test_ci_boots_after_build_and_runs_only_after_both_pass(self):
        for suite, error in (("now-playing", None), ("playback", None), ("now-playing", RuntimeError("boot failed"))):
            result = [{"nodeType": "Test Case", "name": name, "result": "Passed"}
                      for name in SUITES[suite]]
            order = []

            def boot(udid, keyboard):
                self.assertEqual(order, ["build"])
                order.append("boot")
                if error:
                    raise error

            def compile_targets(derived, jobs):
                product = derived / "Build/Products/check.xctestrun"
                product.parent.mkdir(parents=True)
                product.touch()
                order.append("build")

            with TemporaryDirectory() as root, patch("sys.argv", [
                "ui_test", suite, "--prepare-ci-simulator", "--derived-data", root
            ]), patch("tools.ui_test.output", side_effect=[{"devices": {}}, result]), \
                    patch("tools.ui_test.destination", return_value="phone"), patch("builtins.print"), \
                    patch("tools.ui_test.build", side_effect=compile_targets), \
                    patch("tools.ui_test.prepare_simulator", side_effect=boot), patch("tools.ui_test.xcode") as launch, \
                    patch("tools.ui_test.run_session_check") as session:
                launch.side_effect = lambda *_: order.append("xctest")
                session.side_effect = lambda *_, **kwargs: order.append("audio")
                if error:
                    with self.assertRaisesRegex(RuntimeError, "boot failed"):
                        main()
                    launch.assert_not_called()
                    session.assert_not_called()
                else:
                    main()
                    self.assertEqual(order, ["build", "boot", "xctest", "audio"])
                    session.assert_called_once_with(
                        "phone", Path(root).resolve() / "Build/Products/Debug-iphonesimulator/Jukebox.app",
                        disposable=True)
                    launch.assert_called_once()
                    self.assertEqual(launch.call_args.args[0][:3], [
                        "test-without-building", "-xctestrun", str(Path(root).resolve() / "Build/Products/check.xctestrun")
                    ])

    def test_local_boot_wait_finishes_the_build_before_starting_the_simulator(self):
        name = SUITES["accounts"][0]
        passed = [{"nodeType": "Test Case", "name": name, "result": "Passed"}]
        with TemporaryDirectory() as root, patch("sys.argv", [
            "ui_test", name, "--wait-for-boot", "--jobs", "1", "--derived-data", root
        ]), patch("tools.ui_test.output", side_effect=[{"devices": {}}, passed]), \
                patch("tools.ui_test.destination", return_value="phone"), patch("builtins.print"), \
                patch("tools.ui_test.build") as build, patch("tools.ui_test.prepare_simulator") as boot, \
                patch("tools.ui_test.xcode") as launch, patch("tools.ui_test.run_session_check") as session:
            derived = Path(root).resolve()
            product = derived / "Build/Products/check.xctestrun"

            def compile_targets(*_):
                boot.assert_not_called()
                product.parent.mkdir(parents=True)
                product.touch()

            build.side_effect = compile_targets
            launch.side_effect = lambda *_: boot.assert_called_once_with("phone", False)
            main()
            build.assert_called_once_with(derived, 1)
            self.assertEqual(launch.call_args.args[0][:3], ["test-without-building", "-xctestrun", str(product)])
            session.assert_not_called()

    def test_only_ci_acknowledges_the_keyboard_tutorial_on_the_selected_simulator(self):
        name = "testQuickConnectSignInCancellationAndDeviceApproval"
        udid = str(uuid4())
        phone = {"isAvailable": True, "name": "iPhone 17", "deviceTypeIdentifier": "iPhone", "udid": udid}
        devices = {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [phone]}}
        result = {"nodeType": "Test Case", "name": name, "result": "Passed"}
        boot = call(["xcrun", "simctl", "bootstatus", udid, "-b"], check=True, timeout=300)
        tutorial = call([
            "xcrun", "simctl", "spawn", udid, "defaults", "write", "com.apple.keyboard.preferences",
            "DidShowContinuousPathIntroduction", "-bool", "true",
        ], check=True, timeout=300)
        modes = [([], []), (["--wait-for-boot"], [boot]), (["--prepare-ci-simulator"], [boot, tutorial])]
        for flags, expected in modes:
            args = ["ui_test", name, "--xctestrun", __file__, "--derived-data", str(ROOT), "--repeat", "2", *flags]
            with self.subTest(flags=flags), patch("sys.argv", args), patch("builtins.print"), \
                    patch("tools.ui_test.output", side_effect=[devices, result, result]), \
                    patch("subprocess.run") as run, patch("tools.ui_test.xcode") as launch:
                launch.side_effect = lambda *_: self.assertEqual(run.call_args_list, expected)
                main()
                self.assertEqual(launch.call_count, 2)

    def test_repeat_builds_once_and_checks_each_run_before_continuing(self):
        name = SUITES["opening"][0]
        phone = {"isAvailable": True, "name": "iPhone 17", "deviceTypeIdentifier": "iPhone", "udid": "phone"}
        devices = {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [phone]}}
        result = {"nodeType": "Test Case", "name": name, "result": "Passed"}
        with patch("sys.argv", ["ui_test", name, "--repeat", "3", "--derived-data", str(ROOT)]), \
                patch("tools.ui_test.xcode") as build, patch("subprocess.run"), patch("builtins.print"), \
                patch("tools.ui_test.output", side_effect=[devices, result, []]):
            with self.assertRaisesRegex(RuntimeError, "Missing"):
                main()
            self.assertEqual([call.args[0][0] for call in build.call_args_list], ["test", "test-without-building"])

    def test_only_a_pretest_waiter_stall_can_restart_once_with_fresh_results(self):
        stall = ["Testing failed:", "Runner never finished bootstrapping at XCTWaiter(StallHandling)"]
        for lines, attempts in [
            (stall, 2), (["Test Case 'first' started.", *stall], 1),
            (["error: Timed out while launching application via Xcode."], 1),
            (["app.swift:42: error: XCTAssertTrue failed", *stall], 1),
            (["Testing failed:", "Runner crashed"], 1),
        ]:
            with self.subTest(lines=lines), patch("subprocess.Popen") as launch, patch("builtins.print"):
                process = launch.return_value.__enter__.return_value
                process.stdout, process.returncode = lines, 65
                with self.assertRaises(SystemExit):
                    xcode(["test-without-building"], ROOT)
                self.assertEqual(launch.call_count, attempts)
                self.assertEqual(len({call.args[0][-1] for call in launch.call_args_list}), attempts)

    def test_only_available_supported_phones_are_eligible(self):
        def phone(name, kind="iPhone", available=True):
            return {"name": name, "deviceTypeIdentifier": kind, "isAvailable": available, "udid": str(uuid4())}

        default, custom = phone("iPhone 17"), phone("Disposable")
        key = "com.apple.CoreSimulator.SimRuntime.iOS-"
        devices = {
            key + "iPhone19-27-1": [],
            key + "26-4": [phone("iPhone 17")],
            key + "27-0-iPhone19": [default],
            key + "27-0": [custom, phone("iPhone 17", available=False), phone("iPhone 17", "iPad")],
        }
        self.assertEqual(destination(devices, None), default["udid"])
        self.assertEqual(destination(devices, custom["udid"]), custom["udid"])
        with self.assertRaises(RuntimeError):
            destination(devices, uuid4())

    def test_every_selected_case_must_pass_exactly_once(self):
        case = {"nodeType": "Test Case", "name": "first()", "result": "Passed"}
        verify({"testNodes": [{"children": [case]}]}, ["first"])
        for actual in ([], [case, case], [dict(case, result="Skipped")], [dict(case, name="other()")]):
            with self.assertRaises(RuntimeError):
                verify(actual, ["first"])

    def test_reports_failing_assertions_and_skips_build_noise(self):
        self.assertTrue(diagnostic("JukeboxUITests.swift:47: error: assertion failed"))
        self.assertTrue(diagnostic("Test Case 'Queue test' passed"))
        self.assertFalse(diagnostic("CompileSwift normal arm64"))
        self.assertFalse(diagnostic("    t =   2.0s     Tap the button"))

    def test_keeps_the_launch_error_following_xcodes_failure_heading(self):
        report = list(diagnostic_lines([
            "CompileSwift normal arm64\n", "Testing failed:\n",
            "\tUnable to open the simulator.\n", "** TEST FAILED **\n",
        ]))
        self.assertEqual(report, [
            "Testing failed:", "\tUnable to open the simulator.", "** TEST FAILED **",
        ])
        report = list(diagnostic_lines(["Failing tests:", "  MissingCase()"] + ["detail"] * 30))
        self.assertIn("  MissingCase()", report)
        self.assertLessEqual(len(report), 16)

    def test_keeps_missing_symbol_before_linker_failure(self):
        report = list(diagnostic_lines([
            "Undefined symbols for architecture arm64:", "  OfflineQueue.checkpoint, referenced from:",
            "    PlayerStore.o", "ld: symbol(s) not found", "clang: error: linker command failed",
        ]))
        self.assertIn("  OfflineQueue.checkpoint, referenced from:", report)
        self.assertIn("    PlayerStore.o", report)

    def test_only_failed_cases_show_recent_activity_without_input_or_labels(self):
        report = list(diagnostic_lines([
            "Test Case 'first' started.", "   t = 1.0s Tap a button", "Test Case 'first' passed.",
            "Test Case 'second' started.", "    t = 1.0s Type 'secret'",
            *[f"    t = {i}.0s  Find private title" for i in range(1, 11)],
            "    t = 11.0s  Launch dev.jukebox.ios", "Test.swift:1: error: application unavailable",
            "Test Case 'second' failed.",
        ]))
        self.assertEqual(sum(line.startswith("t =") for line in report), 8)
        self.assertIn("t = 11.0s  Launch", report)
        for value in ("Tap", "secret", "private title"):
            self.assertNotIn(value, "\n".join(report))

    def test_individual_checks_are_scoped_and_deduplicated(self):
        first, *rest = SUITES["media"]
        self.assertEqual(selected_tests([first, "media", first]), [first, *rest])
        self.assertEqual(selected_tests([first]), [first])
        with self.assertRaises(ValueError):
            selected_tests(["media", "testMissing"])

    def test_compiler_paths_through_a_workspace_alias_preserve_membership_and_duplicates(self):
        with TemporaryDirectory() as root, patch("tools.project.TARGETS", {"Jukebox": ("App",)}), \
                patch("tools.project.platform.machine", return_value="arm64"), patch("builtins.print"):
            workspace = Path(root).resolve()
            alias = workspace / "alias"
            alias.symlink_to(workspace, target_is_directory=True)
            source = workspace / "App/Example.swift"
            source.parent.mkdir()
            source.touch()
            target = alias / "Build/Intermediates.noindex/Jukebox.build/Debug-iphonesimulator/Jukebox.build"
            inputs = target / "Objects-normal/arm64/Jukebox.SwiftFileList"
            inputs.parent.mkdir(parents=True)
            inputs.write_text(f"{alias}/App/Example.swift\n{target}/DerivedSources/GeneratedAssetSymbols.swift\n")
            with patch("tools.project.ROOT", workspace):
                check_build(workspace)
                inputs.write_text(f"{alias}/App/Example.swift\n{source}\n")
                with self.assertRaisesRegex(ValueError, "duplicates=1"):
                    check_build(workspace)

    def test_target_sources_cannot_cross_into_the_app(self):
        app = list(sources("Jukebox"))
        tests = list(sources("JukeboxUITests"))
        check_inputs("Jukebox", app)
        for invalid in (app + tests, app[:-1], app + app[:1]):
            with self.assertRaisesRegex(ValueError, "source mismatch"):
                check_inputs("Jukebox", invalid)

    def test_suites_match_the_test_target(self):
        source = "\n".join(path.read_text() for path in sources("JukeboxUITests"))
        for names in SUITES.values():
            for name in names:
                self.assertEqual(source.count(f"func {name}("), 1, name)

    def test_ci_shards_preserve_the_entire_local_run_once(self):
        local = selected_tests(["opening", "library", "media", "player"])
        self.assertCountEqual(local, [name for cases in CI_SUITES.values() for name in cases])
        self.assertLessEqual(len(CI_SUITES), 4)
        self.assertGreaterEqual(len(local), 33)
        self.assertIn("testRootHeaderNativeEdgesAndMenus", selected_tests(["library"]))
        self.assertIn("testSearchDarkLargeFocusAndOrigin", local)
        self.assertIn("testOverflowTextMotionLifecycleAndStableActions", local)

    def test_focused_playback_keeps_the_file_checks_shared_with_media(self):
        files = set(CI_SUITES["media"]).intersection(SUITES["player"])
        self.assertEqual(files, {
            "testOriginalAudioExportOffersFilesWithoutStartingPlayback",
            "testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs",
            "testAlbumDownloadsWhileAppIsInBackground",
        })
        self.assertCountEqual(SUITES["playback"], [*CI_SUITES["now-playing"], *files])

    def test_focused_fixtures_do_not_admit_special_device_checks(self):
        extra = "testHomeReordersHidesAndRestoresSections"
        self.assertEqual(selected_tests([extra]), [extra])
        for name in SPECIAL:
            with self.assertRaises(ValueError):
                selected_tests([name])
