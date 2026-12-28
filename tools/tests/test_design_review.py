from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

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
