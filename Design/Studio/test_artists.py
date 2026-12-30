import json
import unittest

from Design.Studio.build import HERE, artist_photos


class ArtistPhotoTests(unittest.TestCase):
    def setUp(self):
        catalog = json.loads((HERE / "catalog.json").read_text())
        self.records = catalog["records"]
        self.portraits = catalog["portraits"]

    def test_albums_by_the_same_artist_share_one_photo(self):
        photos = artist_photos(self.records * 2, self.portraits)
        self.assertEqual(set(photos), {record["artist"] for record in self.records})
        self.assertTrue(all(src.startswith("data:image/webp;base64,") for src in photos.values()))

    def test_guest_credit_needs_its_own_portrait(self):
        lead, guest = list(self.portraits)[:2]
        record = {"artist": lead, "featuredArtist": guest}
        portraits = {lead: self.portraits[lead]}
        with self.assertRaisesRegex(ValueError, "matching portrait"):
            artist_photos([record], portraits)
        portraits[guest] = self.portraits[guest]
        self.assertEqual(set(artist_photos([record], portraits)), {lead, guest})

    def test_missing_artist_is_rejected(self):
        self.portraits.popitem()
        with self.assertRaisesRegex(ValueError, "matching portrait"):
            artist_photos(self.records, self.portraits)

    def test_reusing_another_artists_portrait_is_rejected(self):
        records = [{"artist": "A"}, {"artist": "B"}]
        filename = next(iter(self.portraits.values()))
        with self.assertRaisesRegex(ValueError, "distinct portrait"):
            artist_photos(records, {"A": filename, "B": filename})
