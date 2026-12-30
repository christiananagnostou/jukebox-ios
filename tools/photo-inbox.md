# Optional photo inbox

Stock Jellyfin can scan files that already exist in its [library folders](https://jellyfin.org/docs/general/server/libraries/). Its [image endpoint](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/ImageController.cs) edits the artwork on an existing item. Direct photo uploads from Jukebox require this separate inbox. If a writable library folder is already available in the iOS Files app, choose it in Jukebox and use **Copy** instead.

The inbox is a small WSGI app for a private Linux server running Jellyfin on loopback port 8096. Jukebox uses the same HTTPS origin and Jellyfin sign-in for both. Keep the inbox and reverse proxy as trusted as Jellyfin itself. They see your session token and the photos you choose. Keep authorization headers and request bodies out of logs.

1. Choose a dedicated non-root service account and a photo library already monitored by Jellyfin. Grant the service access only to the intended directories. Jellyfin needs read access to the new files. The inbox must see the same absolute paths that Jellyfin reports for nested folders.
2. Store the configuration outside this checkout, readable only by the service. Use exact Jellyfin user and photo library IDs from the account and library URLs. The first library is the default for Home and Library. The configuration below is an example with invented IDs.

```json
{
  "users": ["11111111111111111111111111111111"],
  "libraries": {
    "22222222222222222222222222222222": "/srv/pictures"
  }
}
```

   If Jellyfin itself has a **Base URL**, add `"jellyfinBasePath": "/jellyfin"` alongside `users`, replacing `/jellyfin` with that path. The inbox uses it when calling Jellyfin on loopback, including when notifying the library of new files. Omit this setting if only the proxy adds the prefix and Jellyfin serves its API at the root. Restart the inbox after updating its code.

3. From this checkout, use Python 3.11+ and an up-to-date [Gunicorn](https://gunicorn.org/reference/settings/) installation. Run the following under your service manager.

```sh
PHOTO_INBOX_CONFIG=/etc/jukebox/photos.json gunicorn --bind 127.0.0.1:8796 --workers 1 --threads 2 tools.photo_inbox:application
```

4. On your private HTTPS reverse proxy, forward only the `/jukebox-photos/` prefix under Jellyfin’s base URL to `http://127.0.0.1:8796/`. Pass through the Authorization, Content-Length, Content-Type and X-Jukebox-Filename headers. Keep the service private and set proxy size and time limits appropriate for your videos. For example, if the phone connects to `https://example.invalid/jellyfin`, the proxy must route `/jellyfin/jukebox-photos/v1/target` to `http://127.0.0.1:8796/v1/target`. An unauthenticated GET through the proxy should return HTTP 401.
5. Try one disposable picture in a nested folder. Check the result in Jellyfin after indexing, then repeat the upload. Identical bytes under the same name are skipped. Different bytes get a numbered filename. To disable uploads remove the proxy route and stop the service.

If **Upload** is missing, check the proxy route. A missing route offers **Copy** in Files. For sign-in errors, check that the proxy forwards the Authorization header. For access errors, check the allowed user, library and filesystem permissions. A failed check can be retried with the same selection, or you can explicitly choose a writable folder in Files. The app asks for confirmation before sending any files.

Each request verifies the signed-in user and accessible photo libraries with Jellyfin. The server resolves folder IDs and refuses paths outside the configured root or through symbolic links. The app requests compatible representations from Photos. The inbox accepts JPEG, PNG, GIF, WebP, MOV, MP4 and M4V with recognized headers up to 2 GiB per file. It checks extensions and signatures, without fully decoding files. Grant access only to trusted uploaders. The service has no delete or replace operation. Leave the app open during uploads.
