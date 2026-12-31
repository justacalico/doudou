# Doudou

A music player that connects to your own media server. Stream your library, or pull from YouTube Music

<p align="center">
  <img src="images/home.png" width="30%" />
  <img src="images/albums.png" width="30%" />
  <img src="images/nowplaying.png" width="30%" />
</p>

<p align="center">
  <img src="images/desktop.png" width="100%" />
</p>

## What it connects to

- **Subsonic** / **OpenSubsonic** - Best tested and recommended
- **YouTube Music** - Full support (disabled in Play Store build for compliance with Google's policies)
- **Jellyfin** - Supported, minor bugs possible
- **Plex** - Works, but less tested. File an issue if you hit problems

## What it does

- Gapless playback with a proper queue and history
- Background audio on mobile and desktop
- Download songs, albums, and playlists for offline listening
- Lyrics support (synced and static)
- Radio mode that keeps the music going
- Automatic transcoding when your server supports it
- System media controls
- Android Auto support
- Android TV support with D-pad navigation and 10-foot UI
- Discord Rich Presence on desktop (show what you're listening to)
- Dynamic themes pulled from album artwork

## Platforms

Android, Android TV, iOS, macOS, Windows, and Linux

## Download

Get stable builds for every platform on **[GitLab Releases](https://gitlab.com/Openlyst/doudou/-/releases)**, or visit the **[landing page](https://openlyst.gitlab.io/doudou)**.

## Releases

Releases are automatic. Commits on `main` use conventional commit prefixes such as `fix:` or `feat:`. GitLab CI runs cocogitto, creates the version commit and tag, mirrors the tag to GitHub, builds every platform there, then syncs the artifacts and changelog back to GitLab Releases. Do not create release tags or run release pipelines by hand.

## Quick start
1. Open the app and hit "Add Server"
2. Pick your backend type (Youtube Music is turned off for Playstore versions)
3. Log in

## FAQ

**Can I use this outside my house?**

Yes, as long as your server is reachable from the internet. A reverse proxy or VPN is a good idea.

**How do downloads work?**

Long-press anything (song, album, playlist) and choose download. It lives in the app, not your public downloads folder.

**Is the desktop UI different?**

Same app, same backend. The layout adapts to screen size. 

## Doudou server

Doudou server is the Rust backend for shared accounts and library state. It owns users, roles, backend definitions, favorites, playlists, history, playback progress, per-device queues, and download records. SQLite stores the data by default; PostgreSQL is supported for larger deployments. The Flutter app stays responsible for playback and downloaded files.

Subsonic/OpenSubsonic, Jellyfin, Plex, and YouTube Music backend definitions are supported. For Subsonic, Jellyfin, and Plex the server brokers media and artwork requests so backend credentials are not sent to clients. YouTube Music playback extraction remains client-side.

### Docker Compose

Create a strong PostgreSQL password made from letters and numbers. Compose places it in the database connection URL. Then start the server:

```bash
export DOUDOU_POSTGRES_PASSWORD='change-me'
docker compose -f docker-compose.server.yml up -d
```

The server listens on port 8461 and PostgreSQL data is stored in the `doudou-postgres-data` volume. Set `DOUDOU_PUBLIC_URL` when clients reach the server through another address:

```bash
export DOUDOU_PUBLIC_URL='https://music.example.com'
```

### Native binary

Build or download the `doudou-server` binary, then run it:

```bash
export DOUDOU_HOST='0.0.0.0'
export DOUDOU_PORT='8461'
doudou-server
```

Without a database setting the server uses a SQLite file named `doudou-server.db` in the working directory. For PostgreSQL, provide a connection string instead:

```bash
export DATABASE_URL='postgres://doudou:change-me@127.0.0.1:5432/doudou'
```

Database migrations run at startup.

### Configuration

| Variable | Description |
| --- | --- |
| `DATABASE_URL` | Database connection string: `sqlite:path` (default `sqlite:doudou-server.db`) or a PostgreSQL URL |
| `DOUDOU_HOST` | Address to bind, default `0.0.0.0` |
| `DOUDOU_PORT` | Port to listen on, default `8461` |
| `DOUDOU_PUBLIC_URL` | Public client-facing URL used for exposure warnings |
| `DOUDOU_SESSION_DAYS` | Session lifetime, default 30 |
| `DOUDOU_LOGIN_ATTEMPTS_PER_MINUTE` | Failed-login limit per account and source address, default 8 |
| `DOUDOU_UPDATE_MANIFEST_URL` | Optional JSON release manifest used for update checks |
| `DOUDOU_UPDATE_COMMAND` | Optional deployment-specific safe update helper |
| `DOUDOU_RESTART_COMMAND` | Optional deployment-specific safe restart helper |
| `DOUDOU_ROLLBACK_COMMAND` | Optional deployment-specific rollback helper |
| `DOUDOU_MIGRATION_BACKUP_COMMAND` | Optional command run before pending database migrations |

Update, restart, and rollback helpers are not configured by default. The server never requires access to the Docker socket. Packaging or service management for a deployment can provide narrowly scoped helpers and expose them through those variables. The server does not download replacement artifacts itself, so an update helper must verify a signature or pinned hash before installing anything.

When a migration backup command is configured, the server runs it before applying pending or inconsistent migrations and refuses to migrate if the backup fails. Migrations run in transactions, so a failed migration does not partially apply its own statements. The deployment rollback helper should restore the pre-migration backup together with the previous server binary or image.

### First run and client access

In the app go to **Settings > Servers > Add server > Doudou server**, enter the server address, username, and password. On a fresh server the first account created through the app becomes the administrator. Later accounts are managed by administrators through the server API.

### Backups and imports

`GET /api/v1/admin/backup` exports server-owned state as JSON for administrators. Legacy `.hmb` backups can be imported with `POST /api/v1/admin/import/hmb`; the response reports imported, skipped, duplicate, and failed records. Downloaded media files stay on each device and are not uploaded during import.

Download records are device-scoped. They let the server report download state and reconcile stale records, but they do not make a file downloaded on one device appear on another.

### Exposure and TLS

The server itself speaks plain HTTP. Use it on a trusted LAN or VPN, or put it behind a reverse proxy with TLS before exposing it more widely. Set `DOUDOU_PUBLIC_URL` to the external HTTPS address so clients do not show a plain-HTTP warning for a properly proxied server.

A minimal reverse proxy needs to forward the normal HTTP headers and long-lived server-sent events. For nginx, proxy the server with `proxy_http_version 1.1`, forwarding for `Host` and `X-Forwarded-For`, and buffering disabled for `/api/v1/events`.

## Compile

You need the Flutter SDK (3.35.0 or newer).

```bash
git clone https://gitlab.com/Openlyst/doudou.git
cd doudou
flutter pub get
```

### Linux desktop extra dependency
Appindicator headers are needed on Debian/Ubuntu:

```bash
sudo apt-get install -y libayatana-appindicator3-dev
```

### Build commands

The Android app uses product flavors: `phone` for the main app and `tv` for Android TV.

```bash
# Android (phone)
flutter build apk --release --flavor phone -t lib/main.dart
flutter build appbundle --release --flavor phone -t lib/main.dart

# Android (phone, Play Store)
flutter build apk --release --flavor phone --dart-define=PLAYSTORE=true -Pplaystore=true -t lib/main.dart
flutter build appbundle --release --flavor phone --dart-define=PLAYSTORE=true -Pplaystore=true -t lib/main.dart

# Android (TV, YouTube Music disabled)
flutter build apk --release --flavor tv --dart-define=PLAYSTORE=true --dart-define=TV=true
flutter build appbundle --release --flavor tv --dart-define=PLAYSTORE=true --dart-define=TV=true

# Android (TV, YouTube Music enabled)
flutter build apk --release --flavor tv --dart-define=PLAYSTORE=false --dart-define=TV=true
flutter build appbundle --release --flavor tv --dart-define=PLAYSTORE=false --dart-define=TV=true

# iOS
flutter build ipa --release

# Desktop
flutter build windows --release
flutter build macos --release
flutter build linux --release
```

## Issues and contributing

Bugs and feature requests go in the [issue tracker](https://gitlab.com/Openlyst/doudou/issues). Pull requests are welcome.

## License

[GPL-3.0](LICENSE)

## Acknowledgements

Doudou (version 16.0.0 and later) is based on [Harmony-Music](https://github.com/anandnet/Harmony-Music) by anandnet.
