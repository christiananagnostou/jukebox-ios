import base64
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from io import BytesIO
import json
import os
from pathlib import Path
import tempfile
from unittest import TestCase
from unittest.mock import Mock, patch

from tools import photo_inbox as inbox


ROOT, FOLDER, PERSON = "a" * 32, "b" * 32, "c" * 32
AUTH = 'MediaBrowser Token="fixture"'
SAMPLE = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=")


class PhotoInboxTests(TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.root = self.base / "Library"
        self.album = self.root / "Trip" / "Coast"
        self.album.mkdir(parents=True)
        self.config = {"users": [PERSON], "libraries": {ROOT: str(self.root)}}
        self.notifications = []
        self.item = dict(Id=FOLDER, Path=str(self.album), Type="PhotoAlbum")
        self.endpoint = f"/v1/items/{ROOT}/{FOLDER}"

    def get(self, auth, endpoint, **params):
        self.assertEqual(auth, AUTH)
        if endpoint == "Users/Me":
            return dict(Id=PERSON)
        if endpoint == "Library/Media/Updated":
            self.notifications.append(params["update"])
            return
        self.assertEqual(params["userId"], PERSON)
        if endpoint == "UserViews":
            return dict(Items=[dict(Id=ROOT, CollectionType="homevideos")])
        self.assertEqual(endpoint, "Items")
        self.assertEqual(params["parentId"], ROOT)
        self.assertEqual(params["ids"], FOLDER)
        return dict(Items=[self.item])

    def request(self, data=SAMPLE, name="Søndag.png", url=None, **headers):
        env = dict(PATH_INFO=url or self.endpoint, REQUEST_METHOD="POST",
                   HTTP_AUTHORIZATION=AUTH, CONTENT_TYPE="application/octet-stream",
                   CONTENT_LENGTH=str(len(data)), HTTP_X_JUKEBOX_FILENAME=base64.b64encode(name.encode()).decode())
        env["wsgi.input"] = BytesIO(data)
        return inbox.handle(env | headers, self.config, self.get)

    def test_invalid_upstream_replies_return_bad_gateway(self):
        config = self.base / "config.json"
        config.write_text(json.dumps(self.config))
        env = dict(PATH_INFO="/v1/target", REQUEST_METHOD="GET", HTTP_AUTHORIZATION=AUTH)
        user = {"Id": PERSON}
        for replies in ([None], [[]], [dict(user, Policy=None)], [user, {"Items": [None]}],
                        [user, {"Items": {}}], [user, {"Items": [{"CollectionType": 4}]}]):
            statuses = []
            handle = partial(inbox.handle, request=Mock(side_effect=replies))
            with patch.dict(os.environ, PHOTO_INBOX_CONFIG=str(config)), patch.object(inbox, "handle", handle):
                result = inbox.application(env, lambda status, _: statuses.append(status))
            self.assertEqual(statuses, ["502 Bad Gateway"])
            self.assertEqual(result, [b""])

    def test_targets_show_only_resolved_identifiers(self):
        for path, folder in [("/jukebox-photos/v1/target", ROOT), (f"/v1/target/{ROOT}/{FOLDER}", FOLDER)]:
            code, result = self.request(url=path, REQUEST_METHOD="GET")
            self.assertEqual(code, 200)
            self.assertEqual(json.loads(result), dict(version=1, library=ROOT, folder=folder, maxBytes=inbox.MAX_BYTES))
        self.assertEqual(list(self.album.iterdir()), [])

    def test_jellyfin_base_path_applies_to_target_write_and_indexing(self):
        self.config["jellyfinBasePath"] = "/family/jellyfin/"
        prefix = "/family/jellyfin"
        user = {"Id": PERSON}
        views = {"Items": [{"Id": ROOT, "CollectionType": "homevideos"}]}
        items = {"Items": [self.item]}
        with patch.object(inbox.http.client, "HTTPConnection") as connection:
            def response(data):
                reply = Mock(status=200)
                reply.read.return_value = json.dumps(data).encode()
                return reply

            client = connection.return_value
            client.getresponse.side_effect = [
                *map(response, [user, views, items, user, views, items]), Mock(status=204)]
            with patch.object(self, "get", inbox.jellyfin):
                code, body = self.request(url=f"/v1/target/{ROOT}/{FOLDER}", REQUEST_METHOD="GET")
                self.assertEqual(code, 200)
                self.assertEqual(json.loads(body)["folder"], FOLDER)
                self.assertEqual(self.request(), (201, b"stored"))
            calls = client.request.call_args_list
            paths = [(call.args[0], call.args[1].split("?")[0]) for call in calls]
            reads = [("GET", prefix + name) for name in ("/Users/Me", "/UserViews", "/Items")]
            self.assertEqual(paths, reads * 2 + [("POST", prefix + "/Library/Media/Updated")])
            for call in calls:
                self.assertEqual(call.kwargs["headers"]["Authorization"], AUTH)
            connection.assert_called_with("127.0.0.1", 8096, timeout=8)
        self.assertEqual((self.album / "Søndag.png").read_bytes(), SAMPLE)
        self.assertFalse((self.root / "Søndag.png").exists())

    def test_invalid_jellyfin_base_path_stops_before_contacting_server(self):
        with patch.object(inbox.http.client, "HTTPConnection") as connection, patch.object(self, "get", inbox.jellyfin):
            for value in ["https://fixture.invalid", "//host", "/../path", "/a//b", "/a?x", None]:
                self.config["jellyfinBasePath"] = value
                with self.subTest(value=value), self.assertRaises(ValueError):
                    self.request()
            connection.assert_not_called()
        self.assertFalse(list(self.album.iterdir()))

    def test_revoked_permission_after_target_prevents_writing_then_allows_retry(self):
        code, _ = self.request(url=f"/v1/target/{ROOT}/{FOLDER}", REQUEST_METHOD="GET")
        self.assertEqual(code, 200)
        self.config["users"] = []
        with self.assertRaises(inbox.Refused) as denied:
            self.request()
        self.assertEqual(denied.exception.status, 403)
        self.assertFalse(list(self.album.iterdir()))
        self.assertFalse(self.notifications)
        self.config["users"] = [PERSON]
        self.assertEqual(self.request(), (201, b"stored"))
        self.assertEqual(self.request(), (200, b"duplicate"))
        self.assertEqual(self.notifications, [self.album / "Søndag.png"])

    def test_preserves_original_and_skips_retries(self):
        existing = self.album / "Søndag.png"
        existing.write_bytes(b"original")
        self.assertEqual(self.request(), (201, b"stored"))
        self.assertEqual(self.request(), (200, b"duplicate"))
        self.assertEqual(self.notifications, [self.album / "Søndag (2).png"])
        self.assertEqual(existing.read_bytes(), b"original")
        self.assertEqual((self.album / "Søndag (2).png").read_bytes(), SAMPLE)
        self.assertEqual(len(list(self.album.iterdir())), 2)
        self.request(url=f"/v1/items/{ROOT}/{ROOT}")
        self.assertEqual((self.root / existing.name).read_bytes(), SAMPLE)

    def test_indexing_delay_does_not_turn_a_successful_upload_into_an_error(self):
        with patch.object(self, "notifications") as notifications:
            notifications.append.side_effect = TimeoutError()
            self.assertEqual(self.request(), (201, b"stored"))
            self.assertEqual(self.request(), (200, b"duplicate"))
            notifications.append.assert_called_once()

    def test_two_inflight_retries_publish_once(self):
        with ThreadPoolExecutor(max_workers=2) as workers:
            results = list(workers.map(lambda _: self.request()[0], range(4)))
        self.assertEqual(sorted(results), [200, 200, 200, 201])
        self.assertEqual(len(list(self.album.iterdir())), 1)

    def test_rejects_anonymous_other_accounts_and_other_libraries(self):
        for headers in [dict(HTTP_AUTHORIZATION=""), dict(url=f"/v1/items/{PERSON}/{FOLDER}"),
                        dict(url="/v1/items"), dict(url="/v1/items/../../path"), dict(REQUEST_METHOD="DELETE")]:
            with self.assertRaises(inbox.Refused):
                self.request(**headers)
        self.config["users"] = []
        with self.assertRaises(inbox.Refused):
            self.request()
        self.assertFalse(list(self.album.iterdir()))

    def test_revalidates_folder_type_and_root_on_every_write(self):
        for invalid in [dict(Type="Video"), dict(Id=PERSON), dict(Path=str(self.base)),
                        dict(Path=str(self.root / ".." / "Library")), dict(Path="")]:
            with patch.dict(self.item, invalid), self.assertRaises(inbox.Refused):
                self.request()
        link = self.root / "Alias"
        link.symlink_to(self.base)
        self.item["Path"] = str(link)
        with self.assertRaises(OSError):
            self.request()
        self.assertFalse((self.base / "Søndag.png").exists())

    def test_truncated_or_unrecognized_uploads_leave_no_files(self):
        for invalid in [dict(data=b"not an image"), dict(name="../image.png"), dict(name="file.html"),
                        dict(name="hidden\n.png"), dict(name=".private.png"), dict(name="video.mov"),
                        dict(CONTENT_LENGTH=""), dict(CONTENT_LENGTH=str(inbox.MAX_BYTES + 1)),
                        dict(CONTENT_LENGTH=str(len(SAMPLE) + 20)), dict(HTTP_X_JUKEBOX_FILENAME="!!")]:
            with self.assertRaises(inbox.Refused):
                self.request(**invalid)
        with patch.object(inbox, "RESERVE", 1 << 70), self.assertRaises(inbox.Refused):
            self.request()
        self.assertFalse(list(self.album.iterdir()))

    def test_existing_link_is_never_followed(self):
        original = self.base / "original"
        original.write_bytes(b"original")
        (self.album / "link.png").symlink_to(original)
        with self.assertRaises(OSError):
            self.request(name="link.png")
        self.assertEqual(original.read_bytes(), b"original")
        self.assertEqual(len(os.listdir(self.album)), 1)
