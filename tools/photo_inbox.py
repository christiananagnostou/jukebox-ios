import base64
import binascii
from contextlib import contextmanager
import errno
import hashlib
import http.client
from http import HTTPStatus
import json
import os
from pathlib import Path
import re
import secrets
import stat
from urllib.parse import urlencode


MAX_BYTES = 2 * 1024**3
RESERVE = 512 * 1024**2
IDENTIFIER = r"[a-fA-F0-9]{32}"
DIRECTORY = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


class Refused(Exception):
    def __init__(self, status):
        self.status = status


def jellyfin(auth, endpoint, *, update=None, **query):
    connection = http.client.HTTPConnection("127.0.0.1", 8096, timeout=8)
    try:
        path = "/" + endpoint + ("?" + urlencode(query) if query else "")
        headers = {"Authorization": auth}
        if update is None:
            connection.request("GET", path, headers=headers)
        else:
            headers["Content-Type"] = "application/json"
            body = json.dumps({"Updates": [{"Path": str(update), "UpdateType": "Created"}]})
            connection.request("POST", path, body=body, headers=headers)
        reply = connection.getresponse()
        if update is not None and reply.status == 204:
            return
        if reply.status in (401, 403):
            raise Refused(reply.status)
        if reply.status != 200:
            raise Refused(502)
        return json.loads(reply.read(1024 * 1024))
    finally:
        connection.close()


@contextmanager
def directory(path):
    fd = os.open("/", DIRECTORY)
    try:
        for component in path.parts[1:]:
            child = os.open(component, DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


def items(reply):
    rows = reply["Items"]
    if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
        raise ValueError("Invalid Jellyfin items")
    return rows


def destination(auth, library, folder, config, get):
    if not auth.startswith("MediaBrowser ") or len(auth) > 4096:
        raise Refused(401)
    user = get(auth, "Users/Me")
    if not isinstance(user, dict) or not isinstance(user.get("Policy", {}), dict):
        raise ValueError("Invalid Jellyfin user")
    uid = user.get("Id")
    if not uid or uid not in config["users"] or user.get("Policy", {}).get("IsDisabled"):
        raise Refused(403)
    views = items(get(auth, "UserViews", userId=uid, includeExternalContent="false"))
    if any(view.get("CollectionType") is not None and not isinstance(view["CollectionType"], str)
           for view in views):
        raise ValueError("Invalid Jellyfin view")
    roots = {view["Id"] for view in views
             if (view.get("CollectionType") or "").lower() in ("homevideos", "photos")}
    allowed = config["libraries"]
    if library is None:
        library = folder = next(iter(allowed), None)
    if library not in roots or library not in allowed:
        raise Refused(403)
    root = Path(allowed[library])
    if not root.is_absolute() or root == Path("/") or ".." in root.parts:
        raise Refused(403)
    path = root
    if folder != library:
        entries = items(get(auth, "Items", userId=uid, ids=folder, parentId=library, recursive="true",
                      fields="Path", includeItemTypes="Folder,PhotoAlbum", limit=2))
        if len(entries) != 1 or entries[0]["Id"] != folder or entries[0]["Type"] not in ("Folder", "PhotoAlbum"):
            raise Refused(409)
        path = Path(entries[0].get("Path") or "")
        if not path.is_relative_to(root) or path == root or ".." in path.parts:
            raise Refused(403)
    return path, library, folder


def filename(header):
    try:
        value = base64.b64decode(header, validate=True).decode()
    except (binascii.Error, ValueError):
        raise Refused(400)
    if (not value or len(value.encode()) > 210 or value != value.strip() or value.startswith(".")
            or any(c in "/\\:" or not c.isprintable() for c in value)):
        raise Refused(400)
    return Path(value)


def media_allowed(extension, head):
    if extension in (".jpg", ".jpeg"):
        return head.startswith(b"\xff\xd8\xff")
    if extension == ".png":
        return head.startswith(b"\x89PNG\r\n\x1a\n") and head[12:16] == b"IHDR"
    if extension == ".gif":
        return head[:6] in (b"GIF87a", b"GIF89a")
    if extension == ".webp":
        return head[:4] == b"RIFF" and head[8:12] == b"WEBP"
    if extension in (".mp4", ".mov", ".m4v"):
        return head[4:8] == b"ftyp" and head[8:12] in (
            b"qt  ", b"isom", b"iso2", b"mp41", b"mp42", b"M4V ", b"avc1")
    return False


def publish(fd, stage, name, length, digest):
    for index in range(1, 101):
        candidate = name.name if index == 1 else f"{name.stem} ({index}){name.suffix}"
        try:
            os.link(stage, candidate, src_dir_fd=fd, dst_dir_fd=fd, follow_symlinks=False)
            os.fsync(fd)
            return candidate
        except FileExistsError:
            existing = os.open(candidate, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
            with os.fdopen(existing, "rb") as current:
                info = os.fstat(existing)
                if not stat.S_ISREG(info.st_mode):
                    raise Refused(409)
                if info.st_size == length and hashlib.file_digest(current, "sha256").digest() == digest:
                    return None
    raise Refused(409)


def store(fd, env):
    if env.get("CONTENT_TYPE") != "application/octet-stream":
        raise Refused(415)
    name = filename(env.get("HTTP_X_JUKEBOX_FILENAME", ""))
    size = env.get("CONTENT_LENGTH", "")
    if not re.fullmatch("[0-9]{1,12}", size):
        raise Refused(411)
    length = int(size)
    if not 0 < length <= MAX_BYTES:
        raise Refused(413)
    disk = os.fstatvfs(fd)
    if disk.f_bavail * disk.f_frsize < length + RESERVE:
        raise Refused(507)
    stream, digest = env["wsgi.input"], hashlib.sha256()
    stage = "." + secrets.token_hex(16) + ".upload"
    out = os.open(stage, os.O_EXCL | os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600, dir_fd=fd)
    try:
        with os.fdopen(out, "wb") as file:
            left = length
            while left:
                chunk = stream.read(min(256 * 1024, left))
                if not chunk:
                    raise Refused(400)
                if left == length and not media_allowed(name.suffix.lower(), chunk):
                    raise Refused(415)
                digest.update(chunk)
                file.write(chunk)
                left -= len(chunk)
            file.flush()
            os.fchmod(out, 0o640)
            os.fsync(out)
        return publish(fd, stage, name, length, digest.digest())
    finally:
        os.unlink(stage, dir_fd=fd)


def handle(env, config, request=jellyfin):
    match = re.fullmatch(
        rf"(?:/jukebox-photos)?/v1/(target|items)(?:/({IDENTIFIER})/({IDENTIFIER}))?", env["PATH_INFO"])
    if not match:
        raise Refused(404)
    action, library, folder = match.groups()
    if env["REQUEST_METHOD"] != ("GET" if action == "target" else "POST"):
        raise Refused(405)
    if action == "items" and not folder:
        raise Refused(400)
    auth = env.get("HTTP_AUTHORIZATION", "")
    if not isinstance(config, dict):
        raise ValueError("Invalid photo inbox configuration")
    base = config.get("jellyfinBasePath", "")
    if not isinstance(base, str) or not re.fullmatch(r"(?:/[A-Za-z0-9_~-][A-Za-z0-9._~-]*)*/?", base):
        raise ValueError("Invalid Jellyfin base path")
    prefix = base.strip("/")
    if prefix:
        prefix += "/"

    def upstream(auth, endpoint, **params):
        return request(auth, prefix + endpoint, **params)

    path, library, folder = destination(auth, library, folder, config, upstream)
    with directory(path) as fd:
        if action == "target":
            if not os.access(".", os.W_OK, dir_fd=fd):
                raise Refused(403)
            return 200, json.dumps(dict(version=1, library=library, folder=folder, maxBytes=MAX_BYTES)).encode()
        added = store(fd, env)
    if added is None:
        return 200, b"duplicate"
    try:
        upstream(auth, "Library/Media/Updated", update=path / added)
    except (Refused, OSError, http.client.HTTPException, ValueError):
        pass
    return 201, b"stored"


def application(env, start_response):
    try:
        with open(os.environ["PHOTO_INBOX_CONFIG"], "rb") as file:
            code, body = handle(env, json.load(file))
    except Refused as error:
        code, body = error.status, b""
    except OSError as error:
        code = {errno.EACCES: 403, errno.EPERM: 403, errno.ENOENT: 409, errno.ELOOP: 409,
                errno.ENOTDIR: 409, errno.ENOSPC: 507, errno.EDQUOT: 507}.get(error.errno, 503)
        body = b""
    except (http.client.HTTPException, ValueError, KeyError, TypeError):
        code, body = 502, b""
    mime = "application/json" if body.startswith(b"{") else "text/plain"
    start_response(f"{code} {HTTPStatus(code).phrase}", [
        ("Content-Type", mime), ("Content-Length", str(len(body))), ("Cache-Control", "no-store")])
    return [body]
