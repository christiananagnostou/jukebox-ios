from contextlib import redirect_stderr, redirect_stdout
import fcntl
from io import StringIO
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from tools import design_review as review


class DesignReviewTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.folder = Path(work.name)
        self.file = self.folder / "review.json"
        self.page = dict(id="queue", title="Undo", note="Check order", media=[["one.png", "After"]])
        self.task = dict(id="top", title="Drawer", note="Test on phone", state="doing")
        self.model = dict(owner="design", build=12, source="Simulator", tasks=[self.task],
                          pages=[self.page])
        (self.folder / "one.png").write_bytes(review.ICON.read_bytes())

    def generate(self):
        self.file.write_text(json.dumps(self.model))
        return review.build(self.folder)

    def test_start_and_resume(self):
        with redirect_stdout(StringIO()), redirect_stderr(StringIO()):
            review.main([str(self.folder), "--init", "design"])
            self.assertEqual(review.build(self.folder), (self.folder / "Design-tasks.html", None))
            self.generate()
            before = self.file.read_bytes()
            with self.assertRaises(SystemExit):
                review.main([str(self.folder), "--init", "other"])
            self.assertEqual(self.file.read_bytes(), before)
            review.main([str(self.folder / "two"), "--init", "books"])
            self.assertTrue((self.folder / "two/Books-tasks.html").exists())
            self.assertIn("jukebox.design.done", (self.folder / "Design-tasks.html").read_text())
            self.assertIn("jukebox.books.done", (self.folder / "two/Books-tasks.html").read_text())

    def test_archive_and_live_link(self):
        self.model["build"] = 9
        _, first = self.generate()
        original = first.read_bytes()
        self.model["build"] = 10
        self.generate()
        self.model["build"] = 12
        (self.folder / "demo.mp4").write_bytes(b"fixture")
        self.page["media"].append(["demo.mp4", "Demo"])
        _, current = self.generate()
        html = current.read_text()
        self.assertLess(html.index("Build-10.html"), html.index("Build-9.html"))
        self.assertIn("demo.mp4", html)
        self.assertEqual(first.read_bytes(), original)
        self.model["pages"] = []
        self.assertEqual(self.generate()[1], current)
        self.assertTrue((self.folder / "Tasks.js").read_text().rstrip().endswith(", 12);"))

    def test_legacy_folder_keeps_its_task_owner(self):
        self.model["owner"] = "book-team"
        page, build = self.generate()
        self.task["title"] = "New chapter list"
        self.generate()
        script = self.folder / "Tasks.js"
        self.assertIn(self.task["title"], script.read_text())
        before = [path.read_bytes() for path in (page, build, script)]
        self.model["owner"] = "design"
        self.task["title"] = "Album artwork"
        with self.assertRaisesRegex(ValueError, "book-team"):
            self.generate()
        self.assertEqual(before, [path.read_bytes() for path in (page, build, script)])
        self.assertFalse((self.folder / "Design-tasks.html").exists())
        self.file.unlink()
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            review.main([str(self.folder), "--init", "design"])
        self.assertFalse(self.file.exists())

    def test_rejects_invalid_capture_before_replacing_list_or_review(self):
        (self.folder / "empty.png").touch()
        (self.folder / "link.png").symlink_to(self.folder / "one.png")
        _, published = self.generate()
        script = self.folder / "Tasks.js"
        before = script.read_bytes(), published.read_bytes()
        self.task["state"] = "done"
        for name in ["../one.png", "empty.png", "link.png", "two.png", "https://site/demo.mp4"]:
            self.page["media"] = [[name, "After"]]
            with self.subTest(name=name), self.assertRaises(ValueError):
                self.generate()
            self.assertEqual(before, (script.read_bytes(), published.read_bytes()))

    def test_invalid_entries(self):
        for changes in [dict(owner="../assets"), dict(build=True), dict(tasks=[self.task] * 2),
                        dict(tasks=[dict(self.task, state="later")]), dict(pages=[self.page] * 2),
                        dict(pages=[dict(self.page, media=[])]), dict(pages={})]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                self.file.write_text(json.dumps({**self.model, **changes}))
                review.build(self.folder)

    def test_mixed_caption_text_stays_text(self):
        label = "</script><b>two & three</b>"
        self.model.update(choices=[["Title", label]], source=label)
        self.page["title"] = self.task["title"] = label
        _, output = self.generate()
        self.assertIn("&lt;b&gt;two &amp; three", output.read_text())
        for path in [output, self.folder / "Tasks.js"]:
            self.assertNotIn(label, path.read_text())
            self.assertIn(r"\u003c/script>", path.read_text())


class SharedReviewTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name).resolve()
        home = root / "Test Home"
        home.mkdir()
        self.board = home / "Jukebox Reviews"
        self.first, self.second = root / "first", root / "second"
        self.first.mkdir()
        self.second.mkdir()
        env = patch.dict(os.environ, HOME=str(home))
        env.start()
        self.addCleanup(env.stop)

    def run_in(self, checkout, *args):
        with patch.object(review, "ROOT", checkout), redirect_stdout(StringIO()) as out:
            review.main(list(args))
        return out.getvalue().splitlines()

    def test_worktrees_share_one_board_and_keep_independent_owners(self):
        url = (self.board / "index.html").as_uri()
        self.assertEqual(self.run_in(self.first, "--board"), [url])
        self.assertFalse(self.board.stat().st_mode & 0o077)
        for checkout, owner in [(self.first, "music"), (self.second, "books")]:
            task_page = self.board / owner / f"{owner.title()}-tasks.html"
            self.assertEqual(self.run_in(checkout, "--owner", owner), [url, task_page.as_uri()])
            alias = checkout / ".reviews"
            self.assertTrue(alias.is_symlink() and alias.samefile(self.board))
            model = alias / owner / "review.json"
            task = dict(id="test", title=owner, note="Check the fixture", state="doing")
            data = dict(owner=owner, tasks=[task], releases=[dict(build=4, title=owner, note="Ready")])
            model.write_text(json.dumps(data))
            self.run_in(checkout, "--owner", owner)
            self.assertEqual(model.read_text(), json.dumps(data))
            self.assertIn(owner, (task_page.parent / "Tasks.js").read_text())
        (self.first / ".reviews").unlink()
        self.assertEqual(self.run_in(self.first, "--board"), [url])
        self.assertTrue((self.first / ".reviews").samefile(self.second / ".reviews"))
        output = (self.board / "Board.js").read_text()
        data = json.loads(output[len("renderBoard("):-3])
        self.assertCountEqual((r[0] for r in data["tasks"]), ["books.test", "music.test"])
        self.assertCountEqual((r["owner"] for r in data["releases"]), ["Books", "Music"])

    def test_shortcut_is_ignored_and_cleaning_checkout_leaves_board(self):
        def git(*args):
            return subprocess.check_output(["git", *args], cwd=self.first, text=True).strip()

        git("init", "--quiet")
        (self.first / ".gitignore").write_bytes((review.ROOT / ".gitignore").read_bytes())
        self.run_in(self.first, "--owner", "books")
        self.assertEqual(git("check-ignore", ".reviews"), ".reviews")
        self.assertEqual(git("ls-files", "--others", "--exclude-standard"), ".gitignore")
        source = self.board / "books/review.json"
        before = source.read_bytes()
        self.assertIn(".reviews", git("clean", "-ndx", "--", ".reviews"))
        (self.first / ".reviews").unlink()
        self.assertEqual(source.read_bytes(), before)

    def test_preserve_existing_shortcuts_and_unrelated_folders(self):
        shortcut = self.first / ".reviews"
        shortcut.write_text("mine")
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            self.run_in(self.first, "--board")
        self.assertEqual(shortcut.read_text(), "mine")
        shortcut.unlink()
        for destination in [self.second, self.second / "missing"]:
            shortcut.symlink_to(destination)
            with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                self.run_in(self.first, "--owner", "books")
            self.assertEqual(shortcut.readlink(), destination)
            shortcut.unlink()
        shortcut.mkdir()
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            self.run_in(self.first, "--board")
        self.assertTrue(shortcut.is_dir() and not shortcut.is_symlink())
        self.assertFalse(any(self.second.iterdir()))
        self.assertFalse((self.board / "books").exists())

    def test_explicit_folder_stays_separate_and_default_refuses_linked_storage(self):
        self.board.symlink_to(self.second)
        self.run_in(self.first, str(self.first / "fixture"), "--init", "fixture")
        self.run_in(self.first, str(self.first), "--board")
        self.assertFalse((self.first / ".reviews").is_symlink())
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            self.run_in(self.first, "--board")
        self.assertFalse(any(self.second.iterdir()))
        self.board.unlink()
        self.run_in(self.first, "--owner", "books")
        source = self.board / "books/review.json"
        source.unlink()
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            self.run_in(self.first, "--owner", "books")
        self.assertFalse(source.exists())
        source.symlink_to(self.first / "fixture/review.json")
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            self.run_in(self.first, "--owner", "books")
        self.assertTrue(source.is_symlink())

    def test_invalid_owner_cannot_publish_or_replace_data(self):
        self.run_in(self.first, "--owner", "books")
        before = (self.board / "Board.js").read_bytes()
        source = self.board / "books/review.json"
        source.write_text('{"owner":"music","tasks":[]}')
        (self.board / "other").symlink_to(self.second)
        for args in [("--owner", "books"), ("--owner", "other"), ("--owner", "../escape"),
                     ("--owner", "bad name"), ("--owner", "test", "--board"),
                     (str(self.second), "--owner", "test"), ("--init", "test")]:
            with self.subTest(args=args), redirect_stderr(StringIO()), self.assertRaises(SystemExit):
                self.run_in(self.first, *args)
        self.assertFalse(any(self.second.iterdir()))
        self.assertEqual(source.read_text(), '{"owner":"music","tasks":[]}')
        self.assertEqual((self.board / "Board.js").read_bytes(), before)


class ReviewBoardTests(unittest.TestCase):
    def setUp(self):
        work = TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.task = dict(id="title", title="Heading", note="Keep the label on one line.", state="doing")
        self.release = dict(build=9, title="Albums", note="Artwork fills the row.",
                            choices=[["Size", "Leaves room for the title."]])

    def put(self, owner, **fields):
        folder = self.root / owner
        folder.mkdir(exist_ok=True)
        (folder / "review.json").write_text(json.dumps({"owner": owner, **fields}))
        return folder

    def data(self):
        script = (self.root / "Board.js").read_text()
        self.assertTrue(script.startswith("renderBoard(") and script.endswith(");\n"))
        return json.loads(script[len("renderBoard("):-3])

    def test_command_and_shared_tasks(self):
        with redirect_stdout(StringIO()) as output:
            review.main([str(self.root), "--board"])
        index = self.root / "index.html"
        self.assertEqual(output.getvalue().strip(), index.resolve().as_uri())
        self.assertEqual(self.data(), {"tasks": [], "releases": [], "studies": []})
        self.assertEqual((self.root / "Jukebox.png").read_bytes(), review.ICON.read_bytes())
        self.put("design", tasks=[self.task])
        self.put("book-team", tasks=[dict(self.task, state="done")])
        self.assertEqual(review.build_board(self.root), index)
        rows = self.data()["tasks"]
        self.assertEqual([row[0] for row in rows], ["book-team.title", "design.title"])
        self.assertEqual([row[3:] for row in rows], [[2, "Book Team"], [1, "Design"]])
        html = index.read_text()
        for text in ("Board.js", "Clear completed", "Show cleared", 'href="#notes"', "Release notes", "setInterval",
                     "visibilitychange", "jukebox.board.", "All owners"):
            self.assertIn(text, html)
        self.assertNotIn("innerHTML", html)
        self.assertNotIn("https:", html)
        with redirect_stderr(StringIO()), self.assertRaises(SystemExit):
            review.main([str(self.root), "--board", "--init", "design"])

    def test_studies_keep_the_same_owner_links_across_edits_and_builds(self):
        lead = self.put("lead", tasks=[])
        design = self.put("design", releases=[self.release])
        for home in (lead, design):
            (home / "Home-study").mkdir()
            (home / "Home-study/index.html").write_text("First study")
        (lead / "Now-Playing-study").mkdir()
        (lead / "Now-Playing-study/index.html").write_text("Current player")
        page = review.build_board(self.root)
        links = [
            dict(owner="Design", title="Home", path="design/Home-study/index.html"),
            dict(owner="Lead", title="Home", path="lead/Home-study/index.html"),
            dict(owner="Lead", title="Now Playing", path="lead/Now-Playing-study/index.html"),
        ]
        self.assertEqual(self.data()["studies"], links)
        self.assertIn('aria-label="Design studies"', page.read_text())
        self.assertNotIn("First study", (self.root / "Board.js").read_text())

        (lead / "Home-study/index.html").write_text("Updated in place")
        (lead / "Build-15.html").write_text("Released")
        before = {file: file.read_bytes() for file in lead.rglob("*") if file.is_file()}
        review.build_board(self.root)
        self.assertEqual(self.data()["studies"], links)
        self.assertEqual(self.data()["releases"][0]["review"], "lead/Build-15.html")
        self.assertEqual(before, {file: file.read_bytes() for file in lead.rglob("*") if file.is_file()})

    def test_board_skips_numbered_invalid_and_linked_studies(self):
        lead = self.put("lead", tasks=[], studies=[dict(path="https://example.org")])
        elsewhere = self.root / "untracked"
        other = elsewhere / "Outside-study"
        other.mkdir(parents=True)
        (other / "index.html").write_text("Other")
        (lead / "Alias-study").symlink_to(other)
        (lead / "Mirror-study").mkdir()
        (lead / "Mirror-study/index.html").symlink_to(other / "index.html")
        (lead / "Empty-study").mkdir()
        (lead / "Empty-study/index.html").touch()
        for name in ["Home-2-study", "Home-study-2", "Home-v2-study", "bad?name-study", ".hidden-study"]:
            (lead / name).mkdir()
            (lead / name / "index.html").write_text("Skip")
        review.build_board(self.root)
        self.assertEqual(self.data()["studies"], [])

    def test_text_only_import_and_local_reviews(self):
        folder = self.put("design", tasks=[], releases=[self.release])
        (folder / "Build-9.html").write_text("review")
        (folder / "Build-11.html").write_text("earlier")
        (folder / "Build-12.html").symlink_to(folder / "Build-9.html")
        (folder / "Build-13.html").touch()
        self.put("books", releases=[dict(self.release, build=10, source="Simulator"), self.release])
        review.build_board(self.root)
        releases = self.data()["releases"]
        self.assertEqual([r["build"] for r in releases], [11, 10, 9, 9])
        self.assertEqual([r["owner"] for r in releases], ["Design", "Books", "Books", "Design"])
        self.assertEqual(releases[0]["review"], "design/Build-11.html")
        self.assertNotIn("review", releases[1])
        self.assertEqual(releases[1]["source"], "Simulator")
        self.assertEqual(releases[3]["review"], "design/Build-9.html")
        self.assertEqual(releases[3]["choices"], self.release["choices"])
        self.assertEqual((folder / "Build-9.html").read_text(), "review")

    def test_board_lock_covers_read_and_replacement(self):
        fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
        self.addCleanup(os.close, fd)
        read, write = review.board_data, review.write
        observed = []

        def check(function):
            def locked(*args):
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                observed.append(args[0].name)
                return function(*args)
            return locked

        with patch.object(review, "board_data", check(read)), patch.object(review, "write", check(write)):
            review.build_board(self.root)
        self.assertEqual(observed[0], self.root.name)
        self.assertIn("Board.js", observed)
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_includes_existing_pages_without_reading_media(self):
        page = dict(id="drawer", title="Drawer", note="More room for books.",
                    media=[["missing.png", "After"]])
        model = dict(tasks=[], pages=[page], build=9, source="Study", checks=[["Expand", "Swipe up."]])
        folder = self.put("design", **model)
        before = (folder / "review.json").read_bytes()
        review.build_board(self.root)
        self.assertEqual((folder / "review.json").read_bytes(), before)
        self.assertEqual(len(list(folder.iterdir())), 1)
        record, = self.data()["releases"]
        self.assertEqual(record["source"], "Study")
        self.assertEqual(record["checks"], model["checks"])
        self.assertIn(page["note"], json.dumps(record))
        self.assertNotIn("missing.png", json.dumps(record))
        self.put("design", **model, releases=[self.release])
        review.build_board(self.root)
        record, = self.data()["releases"]
        self.assertEqual(record["title"], self.release["title"])

    def test_invalid_data_preserves_last_board(self):
        self.put("design", tasks=[self.task])
        index = review.build_board(self.root)
        script = self.root / "Board.js"
        before = index.read_bytes(), script.read_bytes()
        for change in [{}, dict(releases={}), dict(releases=[self.release, self.release]),
                       dict(tasks=[self.task, self.task]), dict(tasks=[None]),
                       dict(tasks=[dict(self.task, state="waiting")]),
                       *(dict(releases=[dict(self.release, **fields)]) for fields in [
                           dict(build=True), dict(build=-1), dict(title=" "), dict(note=3),
                           dict(choices=["ab"]), dict(changes=[["item"]]), dict(checks={})])]:
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "books"):
                self.put("books", **change)
                review.build_board(self.root)
            self.assertEqual((index.read_bytes(), script.read_bytes()), before)
        source = self.root / "books/review.json"
        for malformed in ["{", "[]", '{"owner":"design","tasks":[]}']:
            source.write_text(malformed)
            with self.assertRaisesRegex(ValueError, "books"):
                review.build_board(self.root)
            self.assertEqual((index.read_bytes(), script.read_bytes()), before)

    def test_board_renders_only_known_fields_and_local_paths(self):
        label = '</script><img src=x onerror="alert(1)">'
        record = dict(self.release, note=label, source=label, review="https://example.org/",
                      choices=[[label, label]], private="Never include this")
        folder = self.put("design", releases=[record], tasks=[dict(self.task, title=label)])
        (self.root / "other").symlink_to(folder)
        review.build_board(self.root)
        script = (self.root / "Board.js").read_text()
        self.assertIn(r"\u003c/script>", script)
        self.assertNotIn(label, script)
        self.assertNotIn("https:", script)
        self.assertNotIn("Never include this", script)
        self.assertEqual(self.data()["releases"][0]["choices"], [[label, label]])
        owner = self.root / "books"
        owner.mkdir()
        (owner / "review.json").symlink_to(folder / "review.json")
        with self.assertRaisesRegex(ValueError, "books"):
            review.build_board(self.root)
