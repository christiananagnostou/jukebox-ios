from pathlib import Path
import re
import unittest

from tools.project import ROOT, sources


SESSION_OWNERS = {
    "Networking/HTTPTransport.swift",
    "Networking/MediaHTTPBridge.swift",
    "Playback/MusicTransferSession.swift",
    "Playback/QueuedTranscode.swift",
    "Media/MediaDownload.swift",
    "Connection/PairingChallenge.swift",
}
SESSION = re.compile(r"\bURLSession\s*(?:\(|\.\s*(?:init|shared)\b)")
RAW_READ = re.compile(
    r"\b(?:URLRequest|URLCache|AsyncImage)\s*\(|"
    r"\.\s*(?:catalogPage|catalogWindow|mediaPage|mediaImage|artistDetail|albumDetail|libraryGenres|"
    r"homeGenres|catalogYears|mediaLibraries|musicLibraries|mediaFolders|mediaIndex|photoYears|userViews|verifiedItem|"
    r"albumTracks|catalogYears|playlistTracks|discoveryAlbums|discoverySongs|spotlightAlbums|"
    r"document|originalBook)\s*\(|"
    r"\.\s*(?:similarArtists|playlists|trackInformation|lyrics)\s*\(\s*library\s*:|"
    r"\.\s*artwork\s*\(\s*item\s*:|"
    r"\b(?:client|service|api)\??\.\s*catalog\s*\("
)
VIEW_CACHE = re.compile(r"\bQueryCache\s*[<(]")


def loading_violations(files):
    for file, text in files:
        name = file.as_posix()
        if name.startswith("App/Acceptance/"):
            continue
        if SESSION.search(text) and name.removeprefix("Sources/JukeboxCore/") not in SESSION_OWNERS:
            yield f"{name} creates an independent network session"
        if not name.startswith("App/"):
            continue
        if RAW_READ.search(text):
            yield f"{name} bypasses the scoped catalog or artwork owner"
        if name != "App/Features/Media/MediaArtwork.swift" and VIEW_CACHE.search(text):
            yield f"{name} owns a cache instead of using its browser or space"


class QueryPathTests(unittest.TestCase):
    def test_production_reads_stay_behind_the_existing_owners(self):
        files = ((path.relative_to(ROOT), path.read_text()) for path in sources("Jukebox"))
        self.assertEqual(list(loading_violations(files)), [], "See docs/data-loading.md")

    def test_rules_cover_direct_sessions_and_both_kinds_of_catalog(self):
        app = Path("App/Features/Books/Reader.swift")
        for call in ("URLSession.shared.data(for: x)", "URLSession(configuration: c)",
                     "client.catalogPage(q)", "client.\n  mediaPage(q, offset: 0)", "AsyncImage(url: u)",
                     "service.catalog(query)", "service.document(item)", "source.service.verifiedItem(id)",
                     "api.catalogYears(library: root)", "client.photoYears(in: library)",
                     "api.albumTracks(library: id, album: record)", "service.artwork(item: row)",
                     "api.lyrics(\n  library: id, track: row)", "let local = QueryCache<String, Data>()"):
            with self.subTest(call=call):
                self.assertTrue(list(loading_violations([(app, call)])))
        for call in ("await browser.prepare(request)", "await profile.similarArtists()", "case .catalog(.list)"):
            self.assertFalse(list(loading_violations([(app, call)])))
