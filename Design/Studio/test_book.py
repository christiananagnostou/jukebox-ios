import base64
import io
import json
import unittest
from xml.etree import ElementTree
from zipfile import ZIP_STORED, ZipFile

from Design.Studio.build import HERE, ROOT, illustrated_book


class StudioBookTests(unittest.TestCase):
    def setUp(self):
        self.book = json.loads((HERE / "catalog.json").read_text())["book"]

    def download(self):
        art = HERE / "art"
        encoded = illustrated_book(self.book, art / "cover.webp", art / "headland.webp")
        prefix, content = encoded.split(",", 1)
        self.assertEqual(prefix, "data:application/epub+zip;base64")
        return ZipFile(io.BytesIO(base64.b64decode(content, validate=True)))

    def test_book_download_has_a_cover_and_ordered_chapters(self):
        with self.download() as archive:
            first = archive.infolist()[0]
            self.assertEqual(first.filename, "mimetype")
            self.assertEqual(first.compress_type, ZIP_STORED)
            self.assertEqual(archive.read(first), b"application/epub+zip")
            container = ElementTree.fromstring(archive.read("META-INF/container.xml"))
            package = ElementTree.fromstring(archive.read(container.find(".//{*}rootfile").get("full-path")))
            items = {node.get("id"): node.get("href") for node in package.findall(".//{*}item")}
            self.assertTrue(set(items.values()).issubset(archive.namelist()))
            cover = package.find('.//{*}item[@properties="cover-image"]')
            self.assertEqual(archive.read(cover.get("href")), (HERE / "art/cover.webp").read_bytes())
            spine = [items[node.get("idref")] for node in package.findall(".//{*}itemref")]
            nav = ElementTree.fromstring(archive.read(items["nav"]))
            self.assertEqual([node.get("href") for node in nav.findall(".//{*}a")], spine)
            self.assertEqual(len(spine), len(self.book["chapters"]))
            for path, chapter in zip(spine, self.book["chapters"]):
                document = ElementTree.fromstring(archive.read(path))
                self.assertEqual(document.find(".//{*}h1").text, chapter["name"])
                self.assertEqual([node.text for node in document.findall(".//{*}p")], chapter["paragraphs"])

    def test_readme_sample_matches_studio_download(self):
        with self.download() as studio, ZipFile(ROOT / "docs/ten-minutes-tops.epub") as sample:
            self.assertEqual(sample.namelist(), studio.namelist())
            for name in studio.namelist():
                with self.subTest(name=name):
                    self.assertEqual(sample.read(name), studio.read(name))

    def test_each_author_has_an_ordered_credit(self):
        self.book["authors"] = ["A & B", "Second <writer>"]
        with self.download() as archive:
            package = ElementTree.fromstring(archive.read("book.opf"))
            names = [creator.text for creator in package.findall(".//{*}creator")]
            self.assertEqual(names, self.book["authors"])

    def test_edited_text_round_trips_as_text(self):
        value = '“Salt & pepper” <2> "votes"'
        self.book["title"] = self.book["illustration"] = value
        self.book["chapters"][0]["paragraphs"][0] = value
        with self.download() as archive:
            package = ElementTree.fromstring(archive.read("book.opf"))
            self.assertEqual(package.find(".//{*}title").text, value)
            chapter = ElementTree.fromstring(archive.read("1.xhtml"))
            self.assertEqual(chapter.find(".//{*}p").text, value)
            art = chapter.find(".//{*}img")
            self.assertEqual(art.get("alt"), value)
            self.assertEqual(archive.read(art.get("src")), (HERE / "art/headland.webp").read_bytes())
