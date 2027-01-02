# Changelog

All notable changes to Doudou are recorded here. This file consolidates the
previously per-version files that lived under `changelog/`.

- - -
## v24.4.1 - 2027-01-02
#### Bug Fixes
- 修复导入 hmb 备份时文件无法选择 - (2e59887) - HttpAnimations

- - -

## v24.4.0 - 2027-01-01
#### Features
- 发布多平台服务器构件 - (d112cf8) - HttpAnimations

- - -

## v24.3.0 - 2026-12-31
#### Features
- 添加应用内许可页面入口 - (dcb7eb5) - HttpAnimations

- - -

## v24.2.0 - 2026-12-31
#### Features
- Added a licences row in App Info that opens the licence page for the app and bundled packages.
- 备份导入支持分块上传并移除大小限制 - (db1c3d0) - HttpAnimations
- 备份导入限定到单一账户且服务器后端仅限 YouTube Music - (d2b8e93) - HttpAnimations
- 新增 Doudou 服务器管理设置分区 - (2f8093c) - HttpAnimations
- 备份中排除 Doudou 服务器的本地缓存 - (9081f76) - HttpAnimations
- 支持 DOUDOU_RESET_DB 重置 sqlite 数据库 - (b1fc82c) - HttpAnimations
- 服务器不可用时禁用依赖页面 - (9484764) - HttpAnimations
- 服务器支持 SQLite 并以其为默认数据库 - (a16b23c) - HttpAnimations
- 保存前验证 Doudou 服务器凭据 - (ca7df77) - HttpAnimations
- 提取登录或初始设置逻辑并添加 Doudou 凭据验证 - (48fc11f) - HttpAnimations
- 添加首次登录密码重置 - (60bd272) - HttpAnimations
- 完成 Rust 客户端服务器拆分 - (92d56cd) - HttpAnimations
- 增加 Rust 服务端和客户端集成 - (ecdcf16) - HttpAnimations
#### Bug Fixes
- Fixed GitLab release sync failing when GitHub release assets were not visible yet. The sync now retries until the complete checksummed asset set is available instead of treating an empty or partial response as final.
- 修复 Doudou 服务器下专辑与歌单曲目空白 - (6a7fb69) - HttpAnimations
- 修复大体积 hmb 备份导入失败并大幅加速导入 - (8b96302) - HttpAnimations
- 修复 HTTPS 条目无法连接纯 HTTP 服务器 - (135516c) - HttpAnimations
- 添加 Doudou 服务器时默认使用 HTTP - (0bdae30) - HttpAnimations
- 修复 Linux 插件编译警告 - (6c47841) - HttpAnimations
- 修复服务端测试环境 - (d13f47c) - HttpAnimations

- - -

## v24.1.0 - 2026-12-29
#### Fixes
- Album and playlist pages on Doudou servers no longer show blank tracks: YouTube Music track objects were being re-parsed as raw maps, which emptied every field.
- Importing large backups (.hmb) no longer fails: the upload size limit was raised and the server now only parses the library boxes it needs and writes them in batches, so a full import takes seconds instead of timing out.
- Adding a Doudou server now defaults to plain HTTP instead of HTTPS, matching what the server speaks. Previously a fresh manual entry silently used HTTPS and every request then failed with a TLS handshake error. LAN discovery already used HTTP.
- The Add server picker now lists Doudou server first instead of last.
- Fixed the sync error storm after logging in to a Doudou server. When the server is unreachable the event stream now reconnects with exponential backoff instead of every five seconds, repeated library sync failures back off up to a minute, only the first failure of each streak is logged instead of spamming the console, and orphaned event stream subscriptions can no longer multiply reconnect loops. Connection failures also include the underlying cause (for example "Connection refused") instead of a bare "Server request failed".
- Adding or editing a Doudou server now verifies the username and password against the server before saving, so a typo no longer saves a broken server. When the server has no owner account yet, the first-run setup is used for verification instead of login.

#### Features
- Backup imports now upload in 8MB chunks when the file is large, so importing through reverse proxies with request size limits (like Cloudflare's 100MB) works, and the server no longer has any upload size cap.
- Importing a backup (.hmb) now always targets exactly one account. Admins pick which account receives the import before uploading, and regular users can import backups into their own account.
- Doudou servers now only accept YouTube Music backends. Creating or updating other backend types is rejected by the API.
- 重构应用更新检查 - (671902f) - HttpAnimations
- Added a Rust and PostgreSQL Doudou server with account management, upstream media backends, private libraries, playback state sync, media proxying, backups, imports and Docker deployment.
- Added Doudou server support to the client, including first-run setup, secure session storage, catalog browsing, private library state, downloads and server compatibility warnings.
- Completed the Doudou server client rollout with LAN discovery, server-side event invalidation, offline cached library and playlist browsing, session management, safe update and rollback actions, download reconciliation, upstream playlist mutation support, and a transitional client-direct YouTube Music catalog.
- The Doudou server now uses SQLite by default and no longer requires PostgreSQL for simple setups. A single shared SQL source is translated per dialect at query time and both backends run the same integration test suite, so the two cannot drift apart. Set `DATABASE_URL` to a PostgreSQL connection string for larger deployments.
- When the active server cannot be reached, server-dependent pages and navigation entries are now greyed out and disabled for every server type, and the app drops you onto Library Downloads instead of Home. Downloads inside Library and Settings stay usable, already-downloaded media keeps playing, and contextual actions like "Go to album" and "View Artist" are disabled until the connection recovers.
- Doudou servers now self-heal when the entry is saved as HTTPS but the server speaks plain HTTP. The client detects the failed TLS handshake, retries over plain HTTP, adopts the working scheme and saves it, so entries created before the HTTP default fix connect without manual repair.
- Setting `DOUDOU_RESET_DB` before starting the server wipes the sqlite database files on launch, which gives a clean first-run setup for testing. It has no effect on PostgreSQL deployments.
- Settings now has a Server section for Doudou servers, greyed out for every other server type. Admins can create and manage accounts there (roles, passwords, disabling and deleting users) and import legacy .hmb backups onto the server with a report of what was imported.
- Backups no longer include the local Hive boxes of Doudou servers. Their library state lives on the server, so the client copies are only caches that sync back automatically after a restore.
- Removed the Resync Library Now button from Settings. Library sync is automatic and the manual button should never be needed.
- First server startup now creates the owner account from the server system's username. The initial password is `password`, and the client requires a replacement password before the server can be used.
- Removed the legacy Dart sync server and native headless runner mode. Hive remains only for settings, downloads and offline caches, while synchronized favorites, playlists, history, progress and queue state belong to the server.

- - -

## 24.0.0

- Reworked releases for solo maintenance. cocogitto now creates versions and tags on main, manual and nightly pipelines are gone, platform artifacts only build for release tags, and GitHub artifacts sync back to GitLab Releases with changelog notes and checksums.
- Replaced openlyst.ink update checks and download links with GitLab Releases. The application id is unchanged.
- Removed merge request build banners and nightly badges.
- Ported the landing page to static HTML with the same design and content, and updated the docs, privacy policy and packaging metadata for solo maintenance.

- Fixed Linux crashing on startup when Discord Rich Presence was enabled but Discord was not running. The executable now links `libgcc_s` ahead of the Flutter engine, so Rust connection errors use libgcc's unwinder instead of the incompatible copy exported by affected Flutter Linux engines. The Linux CMake minimum is now 3.13, matching the current Flutter template.
- Fixed the broken CI pipeline. The Android toolchain moved to Gradle 9.5.0, Android Gradle Plugin 9.1.1 and Kotlin 2.4.0 to satisfy the requirements of the newer Flutter release the build runners install, and the Android build drops the support-library multidex and the Gradle flags that AGP 9 removed. The cargokit Gradle script bundled by the Rust plugins is patched in CI because it still calls the project.exec API that Gradle 9 deleted. Golden image tests now tolerate a small pixel difference, and the window manager detection behind the sidebar window buttons is overridable in tests so screenshots render the same on every machine. The search screen test also no longer races the lazily opened history box against its temporary directory cleanup. The GitLab job that triggers the mirrored GitHub build now skips workflow runs that were started before its own dispatch, so an older still-running build can no longer be mistaken for the run it just triggered.
- Fixed the window control buttons overflowing the sidebar while it is minimized. On Windows, macOS and most Linux desktops the close, maximize and minimize buttons now stack vertically in the narrow sidebar instead of spilling past its edge.
- Fixed the favourite heart showing the wrong state right after a new queue starts. The current song favourite check now answers from the local favourites box first and re-checks after the server pull finishes, and a result that comes back after the song already changed is dropped instead of overwriting the new song's status.
- Fixed Android release builds failing on `:app_links:checkReleaseAarMetadata`. The app_links plugin pins compileSdkVersion 31 while the androidx libraries it resolves now require API 34 or later, so every Android library module is built with the same compileSdk as the app.
- Removed leftover Hallmark generator metadata: the `.hallmark` directory and its generated header comments in the landing page design tokens are gone.
- Removed the star request from the Open GitLab row in App Info. The subtitle now just reads "View GitLab source code" in every locale, and the accent-coloured star icon that replaced the emoji is gone.
- Fixed dialog content painting opaque boxes over the translucent modal background. The add-to-playlist track list, the theme and discover content selector options, and the playlist export option buttons no longer repaint the dialog surface, so the blurred background shows through evenly instead of a solid slab sitting on top of it.
- Polished the UI across the app after a screenshot review pass. Missing artwork no longer shows as a solid accent-coloured block: song, album, artist and playlist placeholders now use a neutral surface with a matching icon. Buttons, switches, snackbars and list rows now follow the theme accent with readable contrast, selected sort options are highlighted instead of the unselected ones, and disabled buttons finally look disabled. The player, queue and lyrics screens use theme colours instead of hardcoded black, white and pink, the queue no longer duplicates its header and controls inside the drawer, and the current queue item is outlined instead of a solid accent slab. Settings groups are reordered sensibly with real subtitles instead of repeating the titles, empty states show an icon with a message, and library counts use proper singular/plural wording. Several typos are fixed, including the "shtink sidebar" label and the casual "mate" strings.
- Continued the UI polish with more screenshot review passes. Search results no longer render the "no match" empty state while results are loaded, the selected result tab uses the accent colour instead of the unselected one, and the result page sections share one left edge. Library tabs show section-specific empty messages instead of "No bookmarks!" everywhere, the sort toolbar pins its controls to the right edge, and list cards collapse the empty subtitle slot. Dialogs use a single soft shadow instead of a thick black frame, the export button closes instead of running a zero-file export, the multi-select picker uses real checkbox states instead of indeterminate badges, and the add-to-playlist dialog has a proper close button. The player background always paints a themed backdrop when artwork is missing, the TV focus ring is drawn outside the focused widget instead of hidden underneath it, the swipe-to-delete action uses the error colour instead of the accent, and the home quick-action card no longer stretches across the full window width.
- Fixed more state and polish issues found by the screenshot passes. The artist page now renders its header and tab bar while content loads instead of a bare spinner, the YouTube Music home feed no longer auto-reloads in a loop that hid the error card, and the Songs library tab waits for its fetch flag before showing the empty message. The playlists tab no longer says "No albums in your library", the albums and playlists grids no longer bleed off the screen edges, quick-action cards respect their width cap, and the playlist hero falls back to a muted surface instead of a full-screen accent block. Tap targets now give press feedback since the theme splash and highlight colours were previously disabled, artist rows label subscriber counts, and the search hint, history delete icon and "occured" typo are cleaned up.
- Fixed golden screens that rendered black or a red error box instead of real content: the playlist and album page tests now register their fake controllers before navigating, and the song row is wrapped in its own Material so its accent highlight no longer hides ink splashes.
- Added golden image tests covering the design system, every shared widget, dialogs, player components and every page, with the Inter and Roboto Mono fonts bundled so screenshots render real text. Every page is captured at mobile and desktop sizes in its loading, empty, populated and error states under `test/goldens/goldens/mobile` and `test/goldens/goldens/desktop`. Goldens regenerate with `flutter test --update-goldens`.
- The doudou server connection no longer syncs on a timer. Library data is fetched from the server when the app reads it (on connect, on resume, on server switch and before library screens load) and local writes are pushed to the server right after they happen, so the server is always the source of truth instead of a merged copy of each device. There is no periodic merge anymore: remote changes arrive on the next read, a wiped or fresh server gets repopulated by the client, and a failed push retries on the next write or pull.
- Importing a `.hmb` backup into the doudou server now recreates the app's server list as hosted backends instead of dropping it. Each local server entry becomes a dashboard backend, and its library boxes and `s_<id>_` playlist keys are moved into the hosted remote namespace, so the imported library stays attached to the server it was saved under. The built-in default server is imported too, with its shared unsuffixed boxes renamed into its new namespace. Remote entries copied from another doudou server are skipped, and re-importing the same backup reuses the existing backend instead of duplicating it.
- Fixed favourites and other local playlist pages loading stale or empty data when the active server is hosted on a doudou server: opening a playlist detail now pulls its box from the server before reading it.
- The server web dashboard can now wipe the whole database from the Database section. The reset button asks twice for confirmation and requires the server password in both steps, then empties every synced box and the hosted backend list in a way that propagates to clients: connected devices delete the same data on their next pull instead of pushing it back.
- The settings entry for connecting to a doudou server is now called "Doudou server" instead of "Device sync", and hosted backends are grouped under "From doudou server". The data lives on the server rather than being copied to each device, so the new name describes it better.
- The sync server now hosts a web dashboard at `/app`, built in Flutter and embedded into the binary so nothing extra has to be installed. It covers first-run password setup when none was chosen yet, login with its own revocable sessions, a password change dialog, downloading and importing `.hmb` backups, a list of synced boxes, and a live tail of the server log. Logins share the same rate limiting as sync clients, and changing the password rotates the stored hash without kicking connected clients offline.
- The sync server can host backends of its own. Backends added through the web dashboard are stored inside the database so they travel with `.hmb` backups and are shared to every connected client over a new `/api/backends` endpoint. Clients show them as read-only remote entries under a "From sync server" section in Settings > Servers; they can be selected like a local server while local entries are never touched. Remote entries get stable negative ids so every device shares the same synced library namespaces, and they disappear cleanly when device sync is turned off.
- The Library page now lists Playlists as its first tab and opens on it by default instead of Albums.

## 23.0.0

- Removed the Wear OS companion app. The watch app, the phone-side watch sync service, the `wear` Android flavor and the CI jobs that shipped Wear OS builds are gone, so new releases no longer include a watch APK. Phone, TV and desktop builds are unaffected.
- The desktop system tray menu now has a Favourite item while a song is playing, so the current track can be added to or removed from favourites straight from the tray icon without opening the window. The item reads Unfavourite once the song is favourited and stays in sync when the favourite state changes elsewhere in the app.
- Page titles are now consistent across the app: Search, Library, Settings and the Songs/Playlists/Albums/Artists/Downloads pages all show their title as a large bold label in the top-left corner with the same spacing, instead of each page placing it differently (the Library title was centered and the Settings title sat noticeably lower). All of them share a single title widget now.
- The search result page now shows the active query in an editable search bar, so fixing a typo or refining a search can be done right on the results page instead of going back and retyping it. Resubmitting reruns the search in place, stores the new query in search history, and pasting a link still opens it directly. The bar appears under the results header on both the tabbed and rail layouts and on the no-match screen.
- Fixed search getting stuck on an endless loading spinner for some queries. A single malformed result item (missing flex columns, a renderer the app does not know, an artist subtitle with an unexpected shape) crashed the whole response parse, so the results screen never finished loading. Malformed items are now skipped one by one, artist results without a subscriber count no longer crash the parser, and a failed search falls back to the no-results view instead of spinning forever. Switching to a result tab and loading more results also recover from backend errors instead of stalling.
- Fixed the settings page title floating far below the top of the window. The settings header now uses the same top spacing as the library and search pages, so "Settings" lines up with the page titles on every other page instead of sitting under a large empty gap.
- Fixed the search page showing a second rounded box inside the search bar. The themed input border and fill leaked through the search field's decoration, so an extra outlined box was drawn around the placeholder text.
- Fixed a YouTube Music request retry loop that could hammer the InnerTube endpoint forever. A non-200 response used to retry the same request recursively with no delay or limit; requests now retry a bounded number of times with exponential backoff and surface a network error when they still fail.
- The home screen now shows a retry card when the YouTube Music feed fails to load instead of staying silently empty, and a malformed cached home entry falls back to a network load instead of crashing the whole home screen.
- Subsonic servers no longer receive the account password inside request urls. Authentication now uses the standard salt plus token scheme, so passwords never appear in urls, image requests, caches or logs.
- Jellyfin and Plex stream urls no longer carry the session token in the query string. Playback, downloads, preloading and artwork load use the X-Emby-Token and X-Plex-Token headers instead, and credentials are stripped from any url before it is written to disk or synced to another device.
- The sync server hashes its password with PBKDF2-HMAC-SHA256 instead of a single SHA-256 round, compares credentials in constant time, and rate limits repeated failed logins. The app no longer stores the sync server password on disk; when the saved token is rejected the sync dialog asks for the password again instead of silently retrying with a stored one.
- Selecting or typing an HTTP address in the add-server or device sync dialogs now warns that the connection is not encrypted.
- Playlists and albums are only marked as downloaded when every track actually made it, the download queue runs as a loop instead of unbounded recursion, and background download errors no longer risk a crash when there is no UI context.
- The status bar now picks light icons on the dark theme and dark icons on the light theme instead of always using light icons, and system font scaling is honoured up to 1.6x instead of being capped at 1.1x.
- The mini player's icon buttons now announce their purpose to screen readers and show hover tooltips.
- Scrolling song lists no longer runs a synchronous file check on the UI thread for every visible tile; the offline thumbnail check happens once per tile and off the critical path.

- Removed the Start radio quick action card from the top of the home page. Supermix already covers the personalised endless-mix case there, and starting a radio is still available from a song's menu and the artist page.
- Removed the dead three-dot menu from the playlist detail screen top bar. The button was always visible but only did something for non-cloud, non-default local playlists, so on the common YouTube Music cloud playlists tapping it did nothing. The functional SortWidget additional-operations menu lower down the screen is untouched.
- Fixed YouTube Music songs silently never starting. Anonymous InnerTube calls increasingly get rejected or handed stream urls that only serve the first part of the file, which the player then stalls on. The resolver now carries the session visitorData harvested at startup (and re-learned from player responses) so requests are treated as real sessions, and it probes the tail of the selected url before trusting it, moving to another InnerTube client when the media host refuses to serve it. Stream urls already sitting in the url cache are verified once on first read and marked, so stale gated entries self-heal instead of breaking playback until they expire.
- YouTube Music songs start playing faster. The InnerTube http client now keeps its connection alive between songs instead of dropping it after a few idle seconds, and it is warmed up at launch, so the stream url request no longer pays a fresh TCP+TLS handshake inside the play action. Songs whose first client response carries no directly usable audio now retry other decipher-free InnerTube clients before falling back to the slower manifest pipeline. The playback cache boxes are opened at startup instead of mid-transition, and prefetching no longer skips the new queue when it replaces a longer one.
- Added a headless sync server so multiple devices can share one library. Running the app with `-server` (or `dart run bin/doudou_server.dart`) starts a CLI server that hosts the library database over HTTP without ever creating a window, and the normal app keeps opening while a server is already running. Clients connect from Settings > Servers > Device sync with the server address and password, and favorites, playlists, recently played, artists, albums, blacklisted playlists, search history and the previous session then sync automatically between devices. Only library data crosses the wire: stream URLs, caches, downloads and device settings stay local. `-importdb <file.hmb>` seeds the server from an existing backup, `/api/export.hmb` produces one back, conflicts resolve last write wins per entry, and a wiped or fresh server gets healed by the clients instead of deleting their data.
- Added a landing page for the project, built as a Flutter web app under `landing/`. It walks through real screenshots of the app, lists the supported servers and platforms, links every platform to the download page, and answers common questions. The site has its own widget tests, a `landing-test` CI job that runs them on pushes and merge requests, and a `pages` job that builds the site to wasm and deploys it to GitLab Pages from the default branch.
- Builds produced from a merge request now show a one-time startup dialog identifying the merge request they came from. The merge request ID and URL are baked into the build via dart-define when the GitLab MR pipeline dispatches the GitHub build, and the dialog offers buttons to copy or open the merge request link. Merge request builds can no longer publish nightly or release artifacts.
- Added a Supermix quick action card on the home screen for YouTube Music, next to Start radio. It builds an endless personalised mix from your favourites and recently played songs, with recommended tracks seeded by songs you like blended in. Since YouTube Music requests are anonymous, the "My Supermix" playlist on the home feed is a generic chart mix rather than a personal one, so it is only used when you have no favourites yet. As the queue nears its end a fresh page is fetched from a different seed song, a few unserved favourites get mixed in, and tracks already played are never repeated.
- The desktop now playing screen now has a queue button that opens the queue drawer. It shows up in the top bar of the expanded player and in the compact player header, so the queue is reachable while in the full screen viewer and in the side panel.
- Removed the in-between stacked layout from the full screen now playing view. Portrait-ish or short desktop windows used to show an extra card at the bottom with Up Next and Lyrics tabs; those windows now use the compact mobile-style player instead. The queue and lyrics are still reachable from the queue button, the side panel and the lyrics button.
- Tapping a song in the home rows (Favorites, Continue listening, Because you like these artists, Fresh picks and the YouTube Music feed rows) now starts a radio seeded by that song instead of queueing the whole row like a playlist. On non-YouTube Music servers, or when "Auto-start radio" is turned off in settings, tapping a song still plays the row as a queue.
- Fixed Start Radio doing nothing in most cases. Starting a radio now always clears the queue first and fills it with the seed song plus the radio tracks, instead of appending them to the old queue where they could be dropped as duplicates or end up behind unrelated songs. Artist radios also play the radio tracks now rather than whatever happened to sit at the top of the previous queue, and starting a radio on the currently playing song keeps it playing without restarting. A crash in the watch playlist parser (missing tab endpoint on some songs) that silently killed the radio fetch is fixed too. Radio starts, continuations and failures are now logged in playback diagnostics.
- The hover background on the close, minimize and maximize window controls is now a small circle instead of a square, matching the rounded macOS style.
- Upcoming songs now play through network dropouts like on YouTube Music. While a track plays, the audio of the next two queue items downloads in the background to a small rolling cache, so the next song still plays when the connection is gone instead of never loading. Preloaded files are downloaded one at a time to avoid competing with the playing stream, are only treated as playable once fully written, and are cleared once they fall outside the upcoming window.
- Removed the radio mode button from the desktop now playing bar.
- The library page header subtitle no longer shows "/ Your music collection." after "Overview", in every language.
- Fixed preloaded and cached songs showing as playing with an advancing timeline but producing no audio on iOS. Preloaded audio was always saved with an `.mp3` name even when the stream was an mp4 container, so the platform player decoded it as silence. Preloaded files are now saved with the extension matching the real codec, cached files that were saved under the wrong extension are renamed from their recorded mime type before playback, and songs playing from a cache file without a downloaded thumbnail now fall back to their remote artwork instead of the placeholder.
- Replaced the leftover Harmony Music artwork in the Android splash screen and adaptive icon resources with the Doudou icon. The mipmap foreground used by the launch splash still shipped the old waveform logo, and the monochrome variants did too. The adaptive icon now also declares a monochrome layer so themed icons work on Android 13 and up.
- Added an embedded MCP server on desktop so AI assistants and other Model Context Protocol clients can control the player. It is off by default and can be enabled under Settings > Misc > MCP server, where the port is configurable (default 8462). The server binds to loopback only, speaks the standard streamable HTTP transport at `http://127.0.0.1:8462/mcp`, and exposes playback controls (play, pause, next, previous, seek, volume, shuffle, repeat), queue management (list, jump, remove, clear, enqueue, play next), a favourite toggle, search against the active music server, and library playlist browsing, plus readable resources for the playback state and the queue.
- The MCP server's `list_playlists` tool now includes the built-in library collections (Recently Played, Favourites, Cached/Offline and Downloads) ahead of the server playlists, each with its current song count. `get_playlist_songs` accepts their ids (LIBRP, LIBFAV, SongsCache, SongDownloads) and reads the tracks straight from the local boxes, newest first for Recently Played, so assistants can browse and queue downloads and favourites like any other playlist.
- Removed the small purple accent dot shown next to page and section titles on the Library and Search pages and in the home screen section headers.

## 22.0.0

- CI builds now stamp the pubspec version with the workflow run number (for example 22.0.0+42), so every build is uniquely identifiable instead of sharing the same version.
- The play button in the full screen player now shows a loading spinner while a song is loading or buffering, matching the bottom bar. Taps on it are ignored until the song is ready.
- Shuffle now spreads songs by the same artist through the queue instead of leaving them in random clumps. Shuffle All, Shuffle Favorites, Shuffle Downloads and reshuffling the queue all use the new ordering, so shuffled playback no longer feels like it keeps landing on the same few songs.
- Songs start playing faster. The next track's stream URL is now resolved in the background while the current song is still playing, so skipping ahead no longer waits on a network request. Duplicate requests for the same song are coalesced into a single fetch. On Linux and Windows, the underlying mpv player no longer writes its demuxer cache to disk, no longer waits for a cache target before starting, and FFmpeg's stream probing is limited to a short window instead of its multi-second default, cutting several seconds off the delay between tapping a song and hearing audio. Playback diagnostics now also capture mpv's internal logs when enabled, which helps track down the remaining startup cost.
- Songs now start much faster on YouTube Music. Stream urls are resolved with a single InnerTube player request over a reused HTTP connection instead of downloading the watch page, extra manifests and per-stream checks, cutting several seconds off the time between tapping a song and hearing it. The previous pipeline still runs as a fallback for songs that need it.
- The empty home screen now shows an icon, a short hint and a call to action instead of a lone line of text. With a server configured the button opens the Library tab to start adding music; with no server it goes to Settings to add one.
- The search field's clear button now only appears once there is text to clear instead of sitting in the field permanently.
- Increased the default playback diagnostics log limit from 400 to 1000 events and added a "Log limit" setting so users can change the number of stored diagnostic events to any value they want.
- Added a favourite button to the iOS lock screen and Control Center Now Playing controls, so the current song can be liked or unliked without unlocking the phone. The heart reflects the song's favourite state.
- Moved remaining hardcoded user-facing text into the localization files and added English, Chinese and Russian translations. This covers the demo server dialog, Discord settings, playback error messages, queue and sidebar labels, file picker titles, TV and Wear OS screens, the system tray menu, Android Auto templates and Discord Rich Presence. Local playlist descriptions ("Piped Playlist", "Library Playlist") are now translated at display time.
- Added a nightly build indicator in Settings > App Info, controlled by the `NIGHTLY` compile-time flag.
- Fixed some songs on iOS/macOS showing twice their real length and then
  playing silence for the extra half. The audio source is now clipped to the
  true track duration so the song actually ends on time, song durations stored
  in the cache can no longer be polluted by the platform's doubled-duration
  bug, and the existing correction now falls back to the song's length label
  and stream size when metadata is missing or corrupted.
- Removed the queue button from the now playing bottom bar on mobile/compact layouts. The queue is still reachable from the side panel and other entry points.
- Fixed the queue panel and queue drawer sliding under the status bar on Android and iOS, so the top of the queue is no longer covered.
- Added debug-only playback error logging via `logPlaybackDebugError` for
  YouTube Music stream failures and playback errors.
- Exports on Android and iOS now ask the user where to save instead of writing
  to the app directory. Downloaded file exports and backups use the system
  folder/save pickers, and playlist exports (JSON/CSV) use the system save
  dialog. The "Exported file location" setting now opens the Android folder
  picker.
- Fixed playback getting stuck in a retry loop after a native connection error
  (e.g. iOS -1004 "Could not connect to the server"), which previously required
  an app restart. Player error recovery now waits with exponential backoff, is
  capped at 3 attempts, checks that the stream host is actually reachable
  before retrying, and rebuilds the underlying player instance on repeated
  failures instead of only refreshing the signed URL. When retries are
  exhausted or the device is offline a clear error is shown instead of looping.
- Fixed iOS playback failing on cellular data with -1004 "Could not connect to
  the server" until the app was restarted. The loopback proxy that serves
  streams to the player can lose its socket while the app is suspended, after
  which every track fails the same way. The player is now rebuilt on the first
  -1004 instead of the third, and connection failures keep their retry streak
  across song changes so the rebuild is actually reached.
- Fixed user-initiated navigation resetting the connection failure streak
  before the dead loopback proxy could be rebuilt. The recovery budget now
  survives normal playByIndex calls for connection errors and only resets
  after a successful play or a song-scoped error.
- Fixed autoplay stopping on iOS after the app had been playing with the
  screen off for a while. The track transition used to tear down the current
  audio source before the next stream URL was resolved, which ended the app's
  background audio entitlement mid-transition and let iOS suspend the fetch,
  leaving the song-loading flag stuck and suppressing every later
  auto-advance. The next URL is now resolved before the old source is
  removed, a failed fetch resets the loading state and surfaces an error
  instead of wedging, and a load stuck longer than 30 seconds is treated as
  dead so auto-advance can recover on its own. Skip transitions also no
  longer rewind the still-playing song, which briefly restarted the old
  track from the beginning while the next stream URL was being fetched.
- Fixed songs stopping or the next queued track never starting on iOS while
  the phone was locked. Even with the next URL resolved up front, iOS could
  suspend the app in the gap between the old source stopping and the new one
  playing, stalling the platform calls and the local stream proxy until the
  app happened to wake again. Track changes and error retries now hold an
  iOS background task across that gap, released once playback is confirmed,
  on a terminal error, or safely before the system's grant expires.
- The now playing song and queue update the moment a track is tapped instead
  of waiting for the stream URL to resolve. On slow networks the player
  shows the new song with the loading spinner while the URL is fetched,
  rather than appearing to still play the previous song until then.

## 21.0.0 - 2026-08-05

- Bumped version to 21.0.0
- Updated dependencies
- Added Android Auto support
- Added Wear OS companion app with playback controls, shuffle all, favorites, and settings (#207)
- Fixed duplicate lyrics bottom sheets appearing when the lyrics button is tapped rapidly (#208)
- Lyrics bottom sheet now opens immediately, with content loading asynchronously
- Fixed an issue where adding music to playlists on Subsonic servers would fail (#211)
- Fixed album details occasionally failing to load with a HiveError when the downloads box has not been opened yet (#213)
- Added right-click and long-press support to open song options across all song lists, the queue, the artist table, and home screen sections (#212)
- Fixed a crash occurring when the `getWatchPlaylist` response is missing `playlistPanelRenderer` (#214)
- Fixed favorite status not displaying or toggling correctly in song options for Subsonic and other non-YouTube servers (#215)
- Added Android TV support with D-pad navigation, focus highlighting, and 10-foot UI adaptations (#208)
- Added a `tv` product flavor with a leanback launcher, a separate `applicationIdSuffix .tv`, and a `versionCode` offset for Play Store multi-APK delivery
- Disabled YouTube Music on TV builds via the `PLAYSTORE` compile flag, consistent with Play Store phone builds
- Added `TvService` for runtime TV detection using `device_info_plus`
- Added `DoudouLayoutClass.tv` with a wider content area, larger padding, and side navigation for D-pad
- Added a `TvFocusHighlight` widget for visible focus rings on interactive elements
- Disabled sliding panel drag and slidable swipe actions on TV, as there is no touchscreen
- Enabled the queue drawer on TV layouts
- Added Discord Rich Presence support for desktop platforms (Linux, macOS, Windows). Users can enter their Discord Application ID in Settings > Misc to display the current song as their Discord activity status
- Fixed a second window opening as a black screen on desktop. Launching a second instance now focuses the existing window instead (Linux, Windows, macOS)
- Changed the compact desktop volume button to open a vertical volume slider popup on left click. Right-click still mutes or unmutes audio
- Fixed the volume slider having no usable range at low volumes. The slider now applies a perceptual (quadratic) curve across the full 0-100% range instead of flooring non-zero values at 20% internal volume
- Fixed loudness normalization overriding the user's volume preference on Android. The slider value is now multiplied with the loudness adjustment rather than replacing it entirely
- Removed the backdrop blur filter from the lyrics and queue bottom sheets. Both sheets retain their background color, border, and shadow without the blur effect
- Redesigned the desktop now playing experience with a resizable side panel on the right side of the application window, replacing the previous bottom sliding panel
- Added a drag handle between the main content and the now playing panel, allowing users to resize the panel width between 280 and 600 pixels
- The panel width and visibility state are persisted across application restarts using Hive
- Added a show/hide toggle button in the sidebar for the now playing panel, visible in both expanded and collapsed sidebar modes
- Added a fullscreen toggle button in the now playing panel on wide screens (greater than 800 pixels), which expands the now playing view to fill the entire application window with a fade transition
- On narrow screens (800 pixels or fewer), the now playing panel displays a minimize button instead of the fullscreen toggle, consistent with the mobile experience
- The fullscreen and minimize button selection is now based on screen width rather than platform, ensuring correct behavior across window sizes
- Animated the now playing panel sliding in and out when toggled via the sidebar button, using a clipped alignment transition with an ease-in-out cubic curve
- Fixed library section titles overflowing when the main content area is narrowed by the side panel, by wrapping title text widgets with flexible layout and ellipsis truncation
- Fixed a GetX improper use error in the sidebar that occurred when no observable variables were read inside an Obx widget on desktop layouts
- Fixed the resize handle position resetting on each rebuild by converting it to a stateful widget to persist drag position across rebuilds
- Fixed the now playing panel causing layout overflow by replacing the full-screen Player widget with StandardPlayer, wrapped in a MediaQuery override to respect the panel's constrained dimensions
- Updated the compact now playing layout to use LayoutBuilder constraints instead of MediaQuery for sizing, preventing overflow inside the constrained side panel
- Adjusted the queue drawer bottom margin on desktop to account for the removal of the mini player bottom bar
- Made PanelController methods safe to call when not attached, returning early instead of asserting, to support the desktop side panel layout where no SlidingUpPanel is used
- Reordered the Windows and Linux window control buttons to close, maximize, minimize (x, +, -) to match the sidebar layout (!112)
- On Hyprland (Wayland), only the close button is now shown since client-side minimize and maximize are not supported (!113)
- On KDE (Plasma), the in-app window controls are now hidden since the window manager draws its own title bar (!114)
- Fixed YouTube Music playback, including 403 errors, by switching to a patched `youtube_explode_dart` fork and moving `just_audio_media_kit` in-tree (!117)
- Reworked the settings page with a real desktop sidebar, updated server add/edit dialogs, and improved accessibility text (!119)
- Fixed theme changes not applying, including when following system brightness, by syncing `onThemeChange` with `appThemeProvider` (!120)
- Fixed a crash in settings sub-pages caused by looking up localizations on a deactivated widget (!121)
- Fixed album art appearing squashed on the vertical now playing screen (!122)
- Removed unsupported translation JSON files (!123)
- Added a `Now playing layout` setting on desktop to choose between a side panel or a play bar, and fixed the play bar layout on large screens and when changing the setting (!124)
- Removed Riverpod and consolidated app settings and theme management under GetX (!126)
- Fixed a return type warning in `audio_handler` `catchError` handling (!127)
- Fixed the fullscreen player duration display truncating hours for songs over one hour, so 1:03:05 no longer appears as 03:05 (!128)
- Fixed the now playing player showing a fullscreen button instead of a minimize button when opened from the bottom bar on wide screens, so the panel can be closed correctly
- Fixed `PlaybackDiagnosticsService` not being registered before `AudioHandler` initialization (!132)
- Redesigned the App Info settings card with a compact horizontal header and fixed GitLab description text truncation (!137)

## 20.0.1

- Bump version to 20.0.1
- Apks with 16k alignment (!42)

## 20.0.0

### Added
- Confirmation dialog before deleting a server. (!23)
- Protocol dropdown (HTTPS/HTTP) when adding or editing a server, defaulting to HTTPS. (!27)
- Server URL input now automatically strips existing protocol prefixes. (!27)
- "Your favorites" track row section on the home screen for all providers. (!19)
- App icon displayed next to the app name in the App Info settings section. (!25)
- Heart button in the mobile mini player to quickly favorite/unfavorite the current song. (!29)
- `PLAYSTORE` compile flag that directs the update dialog download button to the Google Play Store instead of the website when building Android releases. (!36)
- `NoOpBackend` stub to gracefully handle the app when no media server is configured. (!37)
- Hidden easter egg to unlock the YouTube Music provider on Play Store builds (long-press the app icon in Settings → App Info). (!37)

### Changed
- Removed sliding transition animations when switching between main tabs and content pages for a snappier experience. (!8)
- Redesigned bottom navigation bar with a cleaner, more compact custom design and integrated mini player. (!16)
- Mobile mini player is now a full-width flat bar instead of a floating pill, with reduced height and smaller album art. (!16)
- Now playing screen no longer auto-opens on mobile when pressing play, matching desktop behavior. (!11)
- Theme mode selector changed from dialog to dropdown with custom styling. (!12)
- All dropdowns redesigned with custom icons, colors, and rounded corners. (!12)
- Removed redundant "Active" badge from Servers settings and desktop two-pane selected section indicator. (!12)
- Favourites quick action card hidden when user has zero favorites. (!18)
- Replaced "Shuffle all" quick action with "Start radio" for YouTube Music servers. (!19)
- YouTube Music users now see a hybrid home feed combining personalized local sections and YouTube Music content. (!19)
- Default synced lyrics highlight style changed to karaoke. (!24)
- "Random" removed from radio labels to avoid implying random song selection. (!19)
- CI pipeline made manual to reduce costs. (!22)
- Removed redundant YouTube Music add server dialog since it does not require login credentials. (!21)
- Removed the compact short desktop mini player state that appeared before the mobile shell took over. (!30)
- YouTube Music is hidden from the "Add Server" provider picker when building with `PLAYSTORE=true`. (!37)
- Fresh installs no longer create a default YouTube Music server when building with `PLAYSTORE=true`. (!37)

### Fixed
- Status bar overlap on mobile. (!9)
- Settings screen layout not extending full height in two-pane view. (!12)
- Theme switching properly updates all UI providers. (!17)
- ListTile rendering and ink splash issues. (!17)
- UI unresponsiveness caused by improper reactive widget nesting. (!17)
- Bottom navbar not navigating away when on settings sub-pages on mobile. (!13)
- Settings header alignment on mobile. (!15)
- Back button visibility in light mode. (!17)
- Now playing bottom bar icon visibility in light mode. (!17)
- Home screen quick action card borders not visible in light mode. (!17)
- Search bar background and border colors in light mode. (!17)
- Switch/toggle "on" state visibility in light mode. (!17)
- Home screen favorite count not updating reactively. (!18)
- Incorrect "Your library is empty" message showing when library sections exist. (!18)
- Radio seeding from a random favorited song instead of a fallback chain. (!19)
- Nested scroll view issues in YouTube Music home feed. (!19)
- Desktop player song title overflow. (!20)
- Full-screen player title text wrapping. (!20)
- Localization strings showing literal `\n` instead of rendering as newlines. (!26)
- Radio mode button now hidden on the now playing bar when not connected to a YouTube Music host. (!32)
- Window controls (close, minimize, maximize) not working on macOS. (!33)
- YouTube Music search results page showing blank due to parsing logic not handling itemSectionRenderer sections. (!34)
- YouTube Music community playlists search parameters updated to use double-letter codes matching ytmusicapi reference implementation. (!34)
- "Add Server" button now visible even when no servers are configured. (!37)

## 19.0.0

- Settings panels are now scrollable. (7e507cf4)
- Adds a new radio mode for YouTube Music (b343dfe4)
- Ensure other servers can't affect other servers (359406c5)
- YouTube Music will show some songs if you have nothing added (37703e9c)
- Fix the desktop bottom bar favorite button not updating when clicked until state refreshed (9a388abd)
- The navbar actions are now centered (275a1a87)
- Switching servers will cancel the current queue (20aa5900)
- Don't show sections with 0 data in the song info panel. (912a1592)
- Format timestamp for song info. (5312d49c)
- Hide quick action cards if they have 0 data. (2e6b01df)
- Fix mini player not updating UI states. (4b769644)
- Show the time stamps in the desktop player. (be2069e6)
- Detailed artist view will scroll with the user content (ab511dec)
- Fix library songs/artists/downloads tabs appearing empty when using non-English locale. (2e311258)
- Fix queue crashes when switching servers with an empty or single-item queue. (2e311258)
- Dont show the username on the top with the back button. (687b5438)

## 18.0.0

- Show song details in the system tray. (0092c7cf)
- Removes top text from home page. (005d4442)
- Updated description. (fc5e3f26)
- Updated version. (7947844b)
- Updated system tray package. (7f524096)
- Remove the scroll bar form the sidebar on desktop. (ebdf4d87)
- Fix the lyric service not working from non yt music servers. (2032c267)
- Polished the lyrics display UI. (4f868907)
- Click on album art to open the full screen player. (bf775058)
- Polish the add to playlist screen. (0573b915)
- Opening the queue will open to the current song playing. (a1ec3595)
- New window controller for desktop (linux, macos, windows). (a7cc8aa2)
- Polished sidebar design for desktop. (be7645bc)
- Polished playing bar design for desktop. (0935c5cd)
- Fix the downloads button like being a differnt scale and size and stuff from the rest of the icons. (e00ff4ef)
- Updated description to "Stream music correctly." (fc5e3f26)
- Updated the new version dialog design. (eab43435)
- Remove wasted space in the home screen. (14b08b32)
- Remove the hover message on the sidebar. (a655332b)

## 17.0.0

- Fix macOS youtube music playback (267de25e)
- Set a smaller default window size for macOS (21ad9177)
- fix add to playlist window not matching the theme of the app (4b2107e2)

## 16.2.0

- Navbar design tweaks (e0dadf10)
- Skeleton refactor for pages up to 50% faster in some pages (d0d1cf67)
- New animations for changing pages (95d41920)
- Fixed the universal back button on subpages in the settings screen (986372df)
- Search bar now supports themeing (1cfa4de9)
- Fixed downloads screen (fc96e63d)
- Fixed songs and artists pages from loading (e04537be)
- Premade playlists now repsond to themes (647cf602)
- Span custom art (d6e103f4)

## 16.1.0

- en_AU patches (9a16a3c3)
- Fix album art animations (fb809ee9)
- Fix Animations not being smooth (fb809ee9)
- Removed getX (3ddd1008)
- Fixed andriod back buttons on some sub pages. (1c8f0b64)

## 16.0.0

- Brand new app
- Everything has been rewritten to just work. We are done with bugs and unimplamented features

## 15.1.0

- fixed nav bar (9a42dc97)

## 15.0.0

### Highlights

- **YouTube Music**: New provider (select in Server type). Search and stream without login. Home shows Harmony-style layout with Quick picks, Popular playlists, Trending; search shows Artists, Playlists, Songs. (1d3a5b45, 93d29057, 376dcba3)
- **General options** (Settings > General): Toggles for Lyrics, Downloads, Volume on player bar, Queue button, Shuffle & repeat (desktop). YouTube Music can be re-enabled on Windows/Linux (off by default on desktop). (da0ce7be)
- **Onboarding**: Language → Theme (System/Light/Dark/OLED) → Accent colour → Get Started. Localized (English, 中文, Русский). When not logged in: welcome message and no-server screen after Get Started. (829b49c0, 731ffa49, 407ec699, 8b25853c)
- **Multi-server**: Add, edit, remove, switch saved servers without reload. Settings > Server lists saved servers; legacy single-server prefs migrate on first load. (6b4e56e4)
- **Detail headers**: Gradient derived from cover image (dominant color, darkened). Fades in over 280ms; no flicker. Shuffle/Play are circular icon-only; Shuffle in horizontal scroll on narrow panels. (2ec5a0c9, 7a1ee1bf, 4d2b0f13)
- **Artist/album/playlist**: Clickable artist names (no underline) open artist page when in library. Albums/Songs tab is animated segmented control (purple pill, 220ms). Tab bar full width, equal segments. (53bd41f9, 9fabeccc, 058aebf3)
- **Now playing**: Single responsive screen (mobile & desktop, breakpoint 900px). Compact: carousel, progress, controls, queue/favorite/lyrics/more. Expanded: album + controls left, Up Next / Lyrics right. Download in more-options: start, cancel, or delete download. Volume control. Close button clears queue and stops playback. (8ad18d8c, 1fe0d40d)
- **Now playing polish (release pass)**:
  - Desktop uses blurred artwork background and improved spacing for smaller heights.
  - Play/pause visual treatment unified (no gradient orb styling).
  - Volume controls support keyboard shortcuts and toggle-style panels.
  - Queue and lyrics panels now hide/show contextually based on availability.
- **YouTube Music follow-based home**:
  - Home supports followed content and guidance when library is empty.
  - Follow actions for artist/album/playlist with per-server persistence. (6b095e67, a700ca2a)
  - Mix-style playlists are excluded from follow surfaces. (386ac306)
- **Search**: Full-width bar. Shows albums, artists, songs for all providers; YouTube Music also shows community playlists. Server URL validation rejects YouTube Music with clear message. (ab357379, 95f963d7)
- **Dates**: Year/month/day (e.g. 2025/02/21) for album Added, Settings build date, log names. (a7a8a12a)

### Design & UI

- **Organic refined** look: AppTokens (Plus Jakarta Sans + Nunito, teal accent, warm dark palette, soft radii). Same tokens on desktop and mobile; light, dark, OLED. (618de3ca)
- **OLED**: Pure black (#000000) everywhere when OLED theme selected. Dark mode uses charcoal (#1C1C1E). (dc21ac99, 30dcaf52)
- **Gemini-style**: Dark palette (#0a0a0c page, #0e0e11 sidebar, etc.). Sidebar: purple logo box, rounded nav tiles, Library label, Settings at bottom. Settings sidebar: section headers, rounded cards, status (e.g. Connected). (dc2b89f1, 8efd0d17)
- **Dialogs**: Apple-style frosted glass (blur, rounded corners, scale/fade). showAppDialog / showAppConfirmDialog / showAppChoiceDialog (Apple* deprecated). Select Language, Theme, accent/custom color redesigned. (618de3ca, c0a6dae2)
- **Mobile**: extendBody so content under nav/player bars; bars use frosted glass. Bottom padding so content not covered by nav bar. (ca8ae532, f9a6a288)
- **Empty states**: Full-width centered icon and text. Home: no header; content starts with quick access and sections. (2318ba40, def33472)
- **Settings**: iOS-style grouped list (Server, Playback, Appearance, About), sub-pages. Connection shows Jellyfin username (User.Name) or "Logged in". Connection box adapts by provider (Local, YouTube Music, Jellyfin/Plex/Subsonic). (21787727, 103a9b0a)
- **Queue/lyrics overlays**:
  - Current track is pinned at the top of queue presentations.
  - Lyrics open at the current playback position.
  - Lyrics tabs/buttons are hidden when lyrics are unavailable.

### Fixes

- **Queue**: Clear queue also clears current track and emits null so player bar hides. (8ad18d8c)
- **Layout**: Mobile nav no longer overflows on resize (Expanded + FittedBox). KeyedSubtree on breakpoint switch avoids _elements.contains assertion. (35471c5c)
- **Dialogs**: showAppleDialog (and Add/Edit server) use actionsBuilder so Navigator.pop uses dialog context, fixes "Looking up a deactivated widget's ancestor" when caller screen already closed.
- **Search**: Bar no longer Expanded inside PageTemplate (layout crash); use fixed width (320px). (8698ce4a, 95f963d7)
- **Server settings**: Subsonic/Navidrome config data shown via displayServerUrl and displayUsername on login/restore. (109d0485)
- **Now playing**: Album/artist lines under title have no underline. Lyrics: no yellow underline (TextDecoration.none). (53bd41f9, 0eb0ffd3)
- **Now playing**: Volume overlay no longer blocks slider drag; tapping outside closes the overlay. (49f0c68d)
- **Now playing**: Added mobile parity for The Mind Electric easter egg behavior. (11ceb9a9)
- **Settings**: Reliable scrolling (AlwaysScrollableScrollPhysics, ConstrainedBox). Add/switch server no longer kicks you off Settings (shell keeps selection). (7e507cf4, 39c966ff)

### Removed

- Android Auto, voice commands (Google Assistant, deep links, MEDIA_PLAY_FROM_SEARCH, shortcuts). (afc85d4c)
- Dynamic Isle / mini player island. Standalone Local Music screen (config in Settings only). (f48c7195, d56153b1)
- Refresh buttons (Library, Albums, Artists, Playlists, Tracks, detail, Rescan). Login screen (main shell always; Connect/Disconnect in Settings). (afede3e4, 37dd6e2a)
- Unused: cached_image.dart, apple_design/glassmorphism.dart. General settings section (OLED/Show album art moved to Theme dialog). Mobile-only UI. (de55fa65, d90127c4, dd32be9f)

### Linux

- YouTube Music disabled in Server type and saved list by default; if current server was YT Music on startup, app switches or disconnects. (23f2a5db)
- YouTube Music playback: media_kit (mpv), setlocale(LC_NUMERIC, "C") before mpv to avoid "Non-C locale" crash. Fallback: ~/.config/mpv/mpv.conf with ao=pulse,pipewire,alsa. Packaged .desktop uses LC_ALL=C. (9cb36b2e, 6a6b23d1)
- Other Linux playback: audioplayers (GStreamer). Install gstreamer, gst-plugins-base, gst-plugins-good, gst-libav. (78a8685e, 49326132)

### Refactors & performance

- **Single codebase**: One set of Dart UI for mobile and desktop; sidebar ≥768px, bottom nav on mobile. No ui/desktop vs ui/mobile split. Navigation in lib/services; theme in lib/ui/theme. (dd32be9f)
- **Dialog API**: showAppDialog, showAppConfirmDialog, showAppChoiceDialog, AppDialogOption. Theme/layout in app_tokens.dart, desktop_theme.dart. (618de3ca)
- **Startup**: System info logging after first frame. Isolates for dominant color, cache/API JSON (Jellyfin, local). List keys, lazy tab loading, Selector for playlists/artists/albums. Now playing: AnimatedBuilder for skip/snap-back (no setState per tick); blur limited to header. (39ea6e90)
- **YouTube Music**: Prefer 96-160 kbps stream; position-based completion fallback on mobile for auto-play/next. (a7e25d5c)
- **Lint**: mounted checks after async (media_details, settings_page); braces in now_playing lyrics. (6b3edae6)
- **Cleanup**: Add-to-playlist consolidated (Create New Playlist in DesktopLayout; used from now-playing and home). ArtistDetailScreen vs ArtistDetailsPage clarified. Page template title: TextDecoration.none. (03357b9f)

## 14.0.0

- New UI for both desktop and mobile. (88e7fd91)
- Don't show desktop sidebar when on small screens. (f1d8d3e3)
- Remove logging. (dd58a214)
- Expand the about Doudou section. (e7263bfa)
- Port the old navbar. (a2cfc97c)
- Settings scales. (c3f0860d)
- New app layouts. (88e7fd91)
- Port the now playing screen. (3f9a3063)
- Spec bump to 14.0.0. (7f75e427)
- Mobile track now goes left from right. (2686a9b5)
- Lyrics icon is now a microphone; only shown when lyrics are available. (a77431a3, 09eba224)
- Fixed animation when reversing a song. (ca12618a)
- Updated dependencies: dio, clipboard, vibration, file_picker. (48c69fe8)

## 13.0.0

- Spec bump to **13.0.0**. (5a22f750)
- Complete UI rewrite with a new adaptive shell and fully replaced login/library/settings screens. (0b3a7fcb)
- Added platform-native app modes: Material for Android and Cupertino for iOS. (07fde17d)
- Added shared UI section definitions for mobile and desktop, with separate layout files for each.
- Added responsive state-safe navigation so current section/search state persists when switching layouts.
- Unified theme + localization controls in the rewritten settings screen (light/dark/system and language selection).
- Removed the entire legacy `lib/UI` implementation so only the rewritten UI stack is active. (bd58872b)
- Added top-bar shuffle controls (Shuffle All + Shuffle Favorites) and removed refresh actions from nav/header areas.
- Added Settings option to switch UI style between System, Material, and Cupertino. (07fde17d)
- Refined Cupertino rendering for a more native iOS/macOS look by using Cupertino scaffolding and controls throughout the rewritten shell.
- Fixed multiple overflow/jank issues in cards, section headers, tiles, and now-playing controls.
- Reduced mobile navigation crowding by using compact label behavior on smaller widths.
- Simplified the mobile UI controls by reducing top-bar and per-track action clutter. (767f737d)
- Reduced mobile bottom navigation to core destinations only.
- Improved Home overview card scaling so it adapts cleanly across narrow and wide layouts.
- Added reusable detailed views for albums, playlists, and artists. (767f737d)
- Added navigation paths from tracks/cards/lists into album and artist detail views. (1c19294c, 1c8f0b64)
- Fix yellow underlined text on the arist_detailed view page. (fbe686bc)
- Fixed mobile artists page showing yellow underlined text by applying consistent text-decoration overrides. (a4486cac)
- Fixed yellow underlied text on the playlist page. (f7539e20)
- Fixed bug on android where the langage setting would override the app's lanage. (10419315)
- No play icon on the artist page on the desktop page. (4d943b13)
- Placeholder artist icon. (3365c13b)
- Don't show albums on deatiled_artist page when no albums are applyable. (a18b2049)
- Implemented updated desktop Library empty-state cards for Genres and Years to match the new design. (407ab26b)
- Use a template for tracks on mobile. (286e0586)
- Made mobile bottom-nav labels always visible so section names are shown on all widths.
- Updated Cupertino mobile bottom navigation to a floating rounded style.
- Added mobile Home quick actions for Shuffle All and Shuffle Favorites.
- Added a playlist-aware track action to remove individual songs directly from a playlist. (cb49efe2)
- Made track context options open immediately on right-click/secondary-click. (13ae70d7)
- Fixed detail header content being covered by the top navigation bar on pages like playlist details. (51ad433e)
- Updated detailed page top-bar styling to better match the liquid glass theme. (ed63b5f7)
- Made detailed page album-art glow colors dynamically derive from each cover image instead of a fixed purple glow. (ea9e6c93)
- Applied the same album-art-derived glow color behavior to the now-playing carousel artwork. (abba86fb)
- Fully integrated shuffle and loop/repeat mode state handling across now-playing UI, audio handler, and queue management. (63ab94a7)
- Fixed multiple reliability gaps: local playlist operations now work in media service manager, desktop playlist play/shuffle actions are functional, queue shuffle indices stay correct after removals, and duplicate audio listeners in app state are prevented. (0d1d59a8)

## 12.1.0

- Spec bump to **12.1.0**. (3d3ae2f1)
- Redesigned shuffle buttons on home page to better match the glass-morphism theme. (ee7607d0)
- Fixed lyrics not loading on desktop - now properly fetches and displays synced lyrics. (e4d4ec33)

## 12.0.1

- Updated donate URL | https://openlyst.ink/support (729930a1)
- Version bump to 12.0.1
- Haptic feedback for favorite button (2391af36)

## 12.0.0

### Added
- Added Downloads page to desktop UI with full download management support. (4b75789e)
- Added Download button to track context menu in desktop UI for offline listening. (23227bee)
- Added track options menu to desktop now playing bar with queue, playlist, album, artist, and download actions. (0800ba03)
- Added "Check for Updates" feature to mobile and desktop settings that checks the OpenLyst API for new versions. (0b46418d)
- Added album art carousel to mobile now playing screen with rotary-style animation; swipe or tap side albums to change tracks. (d00828f5)

### Fixed
- Fixed "No CupertinoLocalizations found" error on mobile pages by using GlobalCupertinoLocalizations delegate. (f2f5ae70)
- Fixed Windows unable to play any music by initializing JustAudioMediaKit for all desktop platforms (Windows, macOS, Linux). (4f4f0f12)
- Fixed Windows local music playback by using correct `file:///` URI format for Windows paths. (223abe4e)
- Fixed SMTC artwork loading errors on Windows when playing local music files.
- Fixed local music album covers not displaying on desktop by adding support for file:// URIs in image widgets. (ae4e16db)
- Fixed local music metadata (title, artist, album, duration) not being read from ID3 tags by adding `audiotags` package. (ec1e06c6)
- Fixed local music albums with various artists creating duplicate album entries by using album artist or folder path for grouping. (91bb00a9)
- Fixed local music embedded album art not being extracted from audio files. (b1c2bd21)
- Fixed desktop home page "See All" buttons and Quick Access cards not navigating to their respective pages. (2c3c79fe)
- Fixed desktop play bar and now playing overlay not showing album art for local music files. (833f49ff)
- Fixed mobile UI not displaying album art for local music files (home, playlists, queue, track lists, album/playlist detail views). (84898fa3)
- Fixed mobile albums page showing yellow underlined text for album names and artist names. (24f02eba)
- Fixed mobile image loading showing error state while loading local files instead of proper placeholder. (24f02eba)
- Fixed mobile songs and favorites pages showing "BOTTOM OVERFLOWED BY 1.00 PIXELS" error by increasing item extent to match actual content height. (24f02eba)
- Fixed mobile search saving every keystroke as a recent search; now only committed searches (submit/tap) are saved. (13632164)
- Fixed adding local music on android.
- Fixed `use_build_context_synchronously` warnings in Quick Connect authentication flow.
- Fixed `use_build_context_synchronously` warning in local music settings artwork cache clearing.
- Fixed `use_build_context_synchronously` warning in settings local music scan completion.
- Fixed downloads not working for Navidrome/Subsonic servers by updating DownloadService to use MediaServiceManager for multi-platform support. (b99e67d7)
- Fixed overflow issues on Downloads page for album cards and track list actions. (61bb86e5)
- Fixed desktop volume slider UI not updating when dragging or clicking mute button. (bad1f1ac)
- Fixed VR headsets loading the Android Auto UI. (5ba4e282)
- Fixed Account Information section not displaying for Navidrome, Subsonic, Plex, and Swing Music servers. (2429249a)
- Fixed Windows volume slider bypassing system volume mixer by disabling WASAPI exclusive mode. (ce08ddeb)
- Fixed desktop light mode to apply across the UI instead of only partially updating. (7946d045)
- Fixed local music "Continue" button not navigating to home screen after successful login. (0941dc47)
- Fixed Subsonic/Navidrome login not navigating to home screen after successful authentication by adding explicit navigation. (a716ea23)
- Fixed mobile queue overlay showing yellow underlined text by adding proper Material wrapper and TextDecoration.none styles. (c7d79ab8)

### Changed
- Added "Smart back" audio toggle (mobile + desktop): if over 20% into a track, first back resets to 0:00; a quick second back goes to the previous track. (a5467766)
- Simplified desktop settings layout to show only implemented options and clean up unused toggles. (3f237ecc)
- Removed icons from home page section headers and shuffle buttons for cleaner mobile UI. (811625e9)
- Removed emojis from login screen feature pills for a more professional appearance.
- **Major codebase cleanup**: Removed all debug print statements (`kDebugMode` blocks) and verbose comments from 87 dart files across the entire codebase including screens, services, providers, widgets, models, and desktop folders. (f970fa45)
- Simplified navigation bar code structure.
- Removed unused `_debugLinuxMpv()` function (~145 lines) from main.dart.
- Dynamic Isle Player is now disabled by default. (c1b6919d)
- Moved the UI to a new folder UI. (f71f4032)
- Refactored mobile Settings screen to use reusable components. (9f98966d)
- Hide Downloads page/tab when using local music mode (since files are already local). (6137ede9)
- Replaced desktop home page quick access cards (Liked Songs, All Albums, All Artists, Shuffle All) with two focused buttons: "Shuffle All" and "Shuffle Favorites". (e031dca0)
- Removed Quick Access section from mobile library page for a cleaner layout. (3b87954c)

### Performance
- Cached `ImageFilter.blur` instances across mobile UI to prevent GPU recomputation on every frame (liquid_glass, mini_player, library, search, favorites). (e47c3a87)
- Converted `Consumer<AppState>` to `Selector<AppState>` with `shouldRebuild` in home, library, songs, and search screens to reduce unnecessary widget rebuilds. (e47c3a87)
- Added 300ms debounce timer to search input to reduce CPU usage during typing. (e47c3a87)
- Added `itemExtent` and `cacheExtent` to `ListView.builder` widgets in home screen for smoother scrolling. (e47c3a87)
- Changed `SliverList` to `SliverFixedExtentList` with fixed item heights in songs and favorites screens for better scroll performance. (e47c3a87)
- Wrapped expensive `BackdropFilter` widgets in `RepaintBoundary` to isolate repaints. (e47c3a87)

### Removed
- Removed non-functional Google Cardboard VR player feature (entire `lib/cardboard` folder and related settings). (0173a810)
- Removed non-functional audio settings: Normalize Volume, Gapless Playback, and Autoplay. (c213aea3)
- Removed Swing Music support. (08ae6998)
- Removed non-functional Collections and Genres sections from mobile library view. (0e8fabd5)

## 11.0.0

### Added

- **Desktop System Media Controls** - Control playback from your OS taskbar/system tray without focusing Doudou.
  - Windows: System Media Transport Controls (SMTC) via `audio_service_win` plugin
  - Linux: MPRIS (D-Bus media controls) via `audio_service_mpris` plugin
  - macOS: Control Center integration (built into `audio_service`)
- **Google Assistant Support** - Voice commands for Android via Google Assistant App Actions:
  - "Play music on Doudou"
  - "Play [artist/song/album] on Doudou"
  - "Play my favorites on Doudou"
  - "Shuffle my music on Doudou"
  - "Next/Previous song on Doudou"
  - "Pause/Resume music on Doudou"
- **Autoplay** - Automatically plays similar music when the queue ends (same artist, album, or random tracks from library). Can be toggled in Audio Settings.
- Added favorite button to the desktop fullscreen Now Playing overlay. (afb2d83f)
- Added favorite button to the desktop player bar.
- Added Easter Egg: Desktop Now Playing view flips horizontally when "The Mind Electric" plays its reversed section (before 2:50). (afb2d83f)

### Changed

- Refactored audio system from 4 platform-specific handlers (~4,200 lines) into a single cross-platform `UnifiedAudioHandler` (~1,550 lines). (474f4890)
- Changed app description to "Play your music with ease". (6f34f5ee)
- **Complete Desktop UI Redesign** with modern styling:
  - Reduced desktop layout code from ~4,055 lines to ~1,940 lines (52% reduction)
  - Modern sidebar with hover effects, accent color highlighting, and organized library sections
  - Sleek bottom player bar with hoverable progress bar, track info, and playback controls
  - Full-screen Now Playing overlay with blurred album art background and tabbed queue/lyrics panel
  - Keyboard shortcuts: Space for play/pause, Ctrl+Arrow for skip
- Desktop Now Playing panel tabs (Up Next, Lyrics) now share the same album art background as the main player view. (859bebd5)
- Album, artist, and playlist detail views now render inline within the desktop layout instead of navigating to a separate page. (b56cb2e0)
- Desktop sidebar is now scrollable when the window height is very small.
- Desktop player bar is now hidden when no music is playing.

### Fixed

- Removed external service references (Spotify, YouTube Music) from code comments.
- Removed implementation-specific developer notes and bash script references from service files.
- Simplified verbose doc comments in UI components while keeping section headers.
- Fixed squished artist cards on desktop by implementing responsive grid (2-8 columns based on width). (0d21564c)
- Fixed "RenderAspectRatio has unbounded constraints" crash in desktop search results. (ff7056f8)
- Fixed mounted check issues causing setState calls after widget disposal in hover callbacks. (ff7056f8, 086b2a13)
- Fixed Now Playing overlay not updating when the current song changes. (039ad858)
- Fixed "BOTTOM OVERFLOWED BY X PIXELS" error on desktop album cards. (5b226455)
- Fixed sidebar overflowing when window is resized very short vertically.
- Fixed detail pages staying open when clicking a different sidebar item.
- Fixed Subsonic library only loading 500 tracks (now uses `search3` pagination to fetch complete library). (8bc4f130)
- Fixed macOS build failure caused by `audiotags` package linking errors (undefined symbols for x86_64). (56363d7e)
- Removed discontinued packages (`touch_bar`, `palette_generator`) and updated `file_picker`/`device_info_plus` to latest versions. (a90cd270)

## 10.0.0

### Added

- Added swipe left/right gesture on the mini player to skip to next or previous songs. (fb96255e)
- Added API key authentication for Jellyfin (X-Emby-Token) as an alternative to username/password login. (e5252af8, f180cbdf)
- Login screen now shows a toggle between "Account" and "API Key" auth methods for Jellyfin. (ac2c84d8)
- Added MarqueeText widget for auto-scrolling text display. (a43877f7)
- Added iOS-style haptic feedback when tapping navbar buttons. (17ed71e6, df3ff7f1)
- Added Developer Website button in Settings to open the Openlyst website. (1f6564ea)
- Added Quick Connect support for Jellyfin - login by entering a code displayed in your Jellyfin server dashboard. (871997c9, 2b339f4f)
- Added new `DesktopTheme` system with modern liquid glass styling for desktop. (18b7c89f)
- Added reusable desktop components: `DesktopGlassContainer`, `DesktopPlayButton`, `DesktopIconButton`, `DesktopNavItem`, `DesktopProgressSlider`, `DesktopGlassButton`. (18b7c89f)
- Added "Add to Playlist" button in desktop Now Playing screen to quickly add the current track to any playlist. (8efd71f2)
- Added new music card components: `MusicCard`, `MusicListTile`, `FeaturedMusicCard`, `QuickAccessCard` with hover effects and glow. (b1ff699a, 42892e85)
- **Local Music Support** - Play music directly from local filesystem directories without a media server. (1c9955d6)
- Added `LocalMusicService` for scanning and playing local audio files (MP3, FLAC, WAV, OGG, M4A, AAC, WMA, OPUS, AIFF, ALAC, APE, WEBM). (1c9955d6)
- Added `AlbumArtService` for fetching album artwork from multiple sources:
  - Embedded metadata extraction using audiotags package
  - Local image files (cover.jpg, folder.png, etc.)
  - Online providers: MusicBrainz and Cover Art Archive APIs
- Added Local Music settings screen for managing music directories. (bcc4e8c4)
- Added artwork settings with online artwork toggle and cache management. (7d5fcc53)
- **Local Playlists** - Full playlist support for local music with create, rename, delete, add/remove tracks, and reorder functionality. (2216573f)
- Added playlist persistence for local music using SharedPreferences. (2216573f)
- **Swing Music Server Support** - Added support for [Swing Music](https://github.com/swingmx/swingmusic), a self-hosted music player and server.
  - Full authentication support using JWT tokens
  - Browse albums, artists, and tracks
  - Playlist management (create, rename, delete, add/remove tracks)
  - Search functionality
  - Favorites/starring support
  - Audio streaming via the Swing Music API

### Changed

- Desktop Now Playing album art glow now uses the dominant color extracted from the album artwork for a more dynamic and immersive visual effect.
- Redesigned the Favorites screen with iOS 26 liquid glass styling.
- Favorites screen now uses LiquidGradientBackground with glassmorphism effects.
- Updated Favorites empty state with glass card and gradient heart icon.
- Added stats card with track count badge to Favorites screen.
- Jellyfin service now reads app version from pubspec.yaml for User-Agent headers instead of hardcoded "1.0.0".
- Now Playing screen title now displays on a single line with YouTube Music-style scrolling for long titles. (78df0dec)
- Support button in Settings now opens the Communist Party of Ireland website. (10f075e3)
- **Complete desktop UI redesign** with modern liquid glass aesthetic matching mobile styling. (11099bb4)
- Desktop sidebar now uses frosted glass effect with gradient accent colors.
- Desktop bottom player bar redesigned with glass effect, gradient progress slider, and modern controls.
- Desktop Now Playing screen updated with album art glow effects and modern styling.
- Desktop home page updated with `QuickAccessCard` components and time-based greeting.
- Desktop page templates now support gradient headers.
- **Desktop Settings** now adapts to local music mode - shows directory management, rescan, and artwork options instead of server settings. (1d277d2f)
- **Mobile Settings** Account Information section now shows local music info (directories count, music source) when using local music. (9269e04b)
- Settings sidebar shows "Local Music" with folder icon when in local mode instead of "Server". (9ff29a05)
- Login screen server type cards now have standardized 88x100 pixel dimensions with proper centering. (4714a507)
- Login screen server type section now scrolls horizontally on desktop to prevent overflow. (68651dfa)
- `CachedImageWidget` and `CachedImage` now support local file paths (file:// URLs and absolute paths). (d26c1f36, 470d0cbe)
- Improved logout functionality to fully clear all persisted data including local music cache. (b814d205)
- Updated to new Openlyst url. (729930a1)

### Fixed

- Fixed download button not responding when tapped (download service listener not connected to AppState).
- Fixed Settings screen logout button being covered by navbar and mini player. (3b2026db)
- Fixed account login failing after attempting API key authentication (stale X-Emby-Token header). (bbe9e07b)
- Fixed album/artist cards overflowing by 4 pixels on desktop home page.
- Fixed "Callback invoked after it has been deleted" crash when changing tracks on desktop by recreating the AudioPlayer instance for each track, fully isolating native media_kit/mpv callbacks.
- Fixed track duration timestamps in desktop Now Playing "Up Next" queue showing incorrect values (was treating milliseconds as seconds).
- Fixed Subsonic track durations displaying incorrectly (Subsonic API returns seconds, now properly converted to milliseconds).
- Fixed Subsonic service skipping the 2nd song in queue.
- Fixed Subsonic favoriting not persisting (track refresh was replacing starred tracks with new random songs).
- Fixed Subsonic API implementation to spec - shuffle all and favorites now properly fetch all tracks using search3 pagination and getStarred2 endpoints instead of only loading random songs. (8a024e26)
- Fixed local music album art not displaying (CachedNetworkImage only worked with HTTP URLs, not local file paths).
- Fixed local music cache serialization losing imageUrl paths due to Jellyfin-specific JSON format. (48fc51fa)
- Fixed Continue button not working on Local Music Settings screen during initial setup.
- Fixed server type cards overflowing on narrow desktop windows. (68651dfa)
- Fixed desktop lyrics scrolling off-screen or going too low by adding proper clipping and scroll physics constraints. (e288db4c)

## 9.0.0

### Changed

- Redesign the desktop style sheet. (16ef524c)
- New search page for desktop. (4596b098)
- Redesigned the login page for desktop and mobile. (a3314de3)

### Removed

- Removed downloads from the repo.

## 8.2.0

### Added
- Added support for multiple languages. (148083a9)
- Added support for English. (148083a9)
- Added support for Russian. (f1a6e0b5)

### Changed
- Load in either the desktop or mobile UI depending on screen size rather then system. (efff49f0)

### Fixed
- Fixed builds expireing. So now build will no longer be broken after a week. (d263f891)

### Removed
- Removed big screen UI for mobile. (5effff7b)

## 8.1.0

### Added
- Added a demo mode button to the login page. (9a30b218)
- Added keyboard shortcuts on the now playing screen:
  - `Shift+N` - Skip to next song
  - `Space` - Play/Pause
  - `F` - Toggle favorite
- Added keyboard shortcuts for navigation on the now playing screen. (c5fcf9a0)

### Changed
- Redesigned the now_playing screen for desktops as the theme was seen as bad by early testers.
- Preload lyrics. (9a567fb7)

### Fixed
- Fixed shuffle and repeat buttons not working on the desktop now playing screen. (3abfbb56)

## 8.0.0

The stable out.

### Added
- Added build support for Fastforge. (b95f554e)
- Build support for **deb**, **rpm**, and **appimage**. (b95f554e)
- Support for building OpenHarmony packages. (37529de2, 7695b180)
- Adds basic support for phoneVR headsets. (624e70cd)

### Changed
- Changed final realse builds to have to include a ``final`` var in order to build from main branch. (be714590)
- Refactored names of changelogs to markdown.
- Desktop album, playlists, and others use one template details file. (43ab6d49)
- Desktop details page now uses a fully scrollabe rather then a content template. (8d0bb4f1)
- Desktop now_playing is now fullscreened
- Redesigned the now_playing screen on desktop.
- Added favorites button to now_playing on desktop.
- Made the controols on the now_playing more compact.
- Build details page from top to down.
- Rewrote the the build script. (8fc9598e, d49ba0ff)
- Load app icon in settings.
- Changed unknown version from "6.0.0" to a unknown error.

### Removed
- Remove subtitle from settings version.

## 7.0.0

### Added
- Comprehensive logging system with file rotation and export capabilities
- Mobile and desktop log viewer in settings
- Detailed playback logging for troubleshooting music playback issues
- Queue operation logging for debugging playlist management
- User-configurable logging toggle (disabled by default for performance) (593089bb)
- New desktop UI
- Show the number of times songs have been played (e5ec1e36)
- Plex service (186e74a7)
- Navidrome service (8c852f23)
- Added the ability to favorite songs (48fb2712, cb7b30e6)
- Added debugging info for favorites
- Ability to download songs on desktop
- Use real history for the mobile search page (26546325)
- Redesigned the mobile search page (6cd5b338)
- Allow custom colours for desktop accents (191e8ee8)

### Changed

- New description
- Logging is disabled by default and can be enabled in settings
- Centralized logic for API requests
- Rewrote the Jellyfin service
- Refactored most of the backend for desktop/mobile network connections (ef272c92)
- Refactored the Jellyfin favorite song functionality (0d5f87d3)
- Refactored `now_playing` to use `app_state` for favorites (0d5f87d3)
- Refactored Plex service for generated URLs
- Fixed race issues when pausing music
- Redesigned mobile home page
- Redesigned mobile library page
- Complete rewrite of EVERY audio service file
- Added smooth scaling animation to desktop now playing screen opening and closing with elastic curve and opacity effects for enhanced user experience. (700c7826)
- Completely redesigned login screen with elegant responsive design supporting both desktop and mobile layouts. Features animated gradient backgrounds, smooth transitions, modern Material Design elements, and improved visual hierarchy for better user experience. (a3314de3)
- Fixed mobile login screen black screen issue by adding proper MaterialApp wrapper and fixing layout constraints with appropriate scrolling behavior.
- Added minimal mobile login header with "Doudou - Welcome" text and slide-in animation for better branding while maintaining clean, focused mobile experience. (a5cfe5f3)
- Mobile login screen now respects phone's system theme (light/dark mode) while desktop maintains custom MaterialApp theming. (90ea6ccf)
- Build realse rather the debug.
- Movies player services to thier own folder.

### Removed
- Removed crossfades
- Removed debugging for images
- Removed debugging for audio states

### Fixed
- Fixed skipping on Linux
- Improved playback diagnostics with comprehensive logging throughout the audio system
- Fixed a bug that often caused the audio player to not work when using local addresses (692bb86e)
- Fixed local addresses often failing (692bb86e)
- Fixed clutter in the debugging terminal (68bc6529)
- Fixed main album art using old Jellyfin code (3867c530)
- Fixed switching queues breaking the audio stream (ccd57be8)
- Fixed Custom Spinlock System: Replaced 9 custom spinlock implementations with proper async Mutex system to eliminate busy-wait loops causing CPU spikes and deadlocks
- Fixed Concurrent Player Operations: Implemented AudioOperationQueue to prevent "Loading interrupted" errors from concurrent _resetPlayerStateCompletely and _tryGaplessPlayback operations (6bef4b6c)
- Fixed User Intent vs Player State Desynchronization: Implemented AudioStateMachine to prevent UI showing play button while audio is paused, ensuring synchronized user intent tracking (e77cfa34)
- Fixed Concatenation Race Conditions: Added operation cancellation tokens to gapless playback operations to prevent conflicts when new audio source changes interrupt ongoing concatenating transitions (e77cfa34)
- Fixed Android Bypass Mode Race: Replaced mutable boolean flags with immutable AndroidServiceManager state machine to prevent inconsistent platform-specific behavior during AudioService errors (92654323)
- Fixed Preloader Race Conditions: Implemented reference counting system in AudioPreloader to prevent cleanup of audio sources while they're being prepared or used by the player (daf06c4a)
- Fixed Queue Modification Race: Added proper mutex synchronization to all AudioQueueManager operations to prevent concurrent queue modifications during shuffle, add, remove operations (aa62ad24)
- Fixed Player Position Race: Implemented atomic position updates with debouncing and seek protection to prevent position jumps during seek operations and buffering events (27ab082b)
- Fixed State Persistence Race: Added debouncing to state persistence calls with StatePersistenceManager to prevent file corruption during rapid state transitions (dcbba1e0)
- Fixed Radio Mode Race Conditions: Implemented synchronized RadioModeStateManager to prevent radio mode UI state from becoming inconsistent with actual streaming behavior during mode transitions (d9f8c941)
- Fixed Touch Bar Race Conditions: Added synchronized TouchBarUpdateManager to prevent concurrent Touch Bar updates during rapid track changes from causing visual glitches on macOS
- Fixed Download Service Race: Implemented DownloadServiceCoordinator to prevent download operations from interfering with active audio streaming by protecting tracks during playback (0e0c8a18)
- Fixed bug for forground services audio_ui's may not update causing ui state on mobile to break until tick update. (82b28dd2)
- Fixed desktop automatic track advancement failing when network timeouts occur. Added retry logic with fallback to transcoded streams and skip to next track on persistent failures to prevent silent playback stops. (82b28dd2)
- Fixed web version audio playback failing due to CORS restrictions by implementing direct download URL fallback for better browser compatibility with Jellyfin media servers. (15870e1c)
- Fixed web version track switching playing multiple audio streams simultaneously by ensuring previous audio source is properly stopped before loading new tracks. (15870e1c)
- Fixed web version audio controls being unresponsive by implementing immediate UI state updates with asynchronous audio operations, matching mobile and desktop handler behavior patterns. (15870e1c)

## 6.0.0

### Added
- Added a button to reload all data from the Jellyfin server. (50ff6304)
- Added an animation that plays when album art changes size. (e040dc1b)
- Added a background for the "Now Playing" screen. (db042d70)
- Automatically build `.apk` files.
- Added an indication if a song is playing locally (downloaded) or streaming.
- Added a "Shuffle Favorites" button for downloaded songs.
- Added new options to the drop-down menu on the "Now Playing" screen. (fd9888be)
- Added a kebab menu (three dots) to the album details page with a download option. (8eee7175)
- Enhanced the kebab menu with "Play Next," "Play Later," and "Add to Favorites" options. (acf3844f)
- Added Android Auto support.
- Added support for the macOS platform. (67933ca7)
- Added a new desktop sidebar. (70afc1fb)
- Added web builds. (59c589f2)

### Changed
- Lyrics are now greyed out if none are available.
- Devices are now locked to vertical orientation.
- Album art is smaller when the song is paused.
- The entire audio backend was refactored, which should hopefully lead to fewer bugs.
- The home page was redesigned.
- The album name is now displayed as the title on the album details page. (d52ca56c)
- "Play All" was changed to "Play" on the album details page. (cc3dbe47)
- The "Play" and "Shuffle" buttons are now bolded on the album details page. (9ccaa5c8, d4799b93)
- The "Download Album" button was moved to the kebab menu in the navigation bar. (83777c9e)
- The "Now Playing" screen was completely redesigned with an improved layout and spacing.
- The mini-player will no longer show when a keyboard is open. (f5366960)
- The search page was completely redesigned with unified results and recent searches. (27e5d7f8)
- Uses a template for the album and playlist screens.

### Removed
- The music visualizer was removed (this is not possible with the current audio provider). (b5bdea60)
- The "Now Playing" option was removed from the settings screen.
- The ability to scroll on the "Now Playing" page was removed. (e26b24bf)
- The year was removed from the album details page. (dbc02d1c)

### Fixed
- Fixed synced lyrics text being hidden in some cases.
- Fixed an issue where offline mode was never set to true.
- Fixed autoplay. (1be46550)
- Fixed recently added albums not showing correctly. (37b49e84)
- Fixed the gapless audio playback. (27e5d7f8)
- Fixed the lyrics overlay so it automatically reloads when the track changes during playback. (c0d67382)
- Fixed images for top results not working on the search page. (c0d67382)
- The search page now shows clean, unified results without section headers.
- Fixed iOS being unable to play audio. (6f98c5c0)
- Fixed the "Now Playing" screen overflowing when a large font size is used. (b6b17383)
- Fixed Linux builds not properly initializing the database. (8e21cdc3)

## 5.0.0

### Added
- Pop-out for tracks. (b00bece1)
- **"Add to Queue"** button. (b2e7d47b)
- **"Play Next"** button. (cdbb2ba8)
- Download manager. (014ae7d0)
- Ability to download playlists.
- "Play All" and "Shuffle" buttons for downloaded songs. (2ed66e5d)
- Ability to download albums.
- Navigate to the album by clicking the album name in **Now Playing**. (f5b9db0f)
- Navigate to the artist page by clicking the artist name in **Now Playing**. (7bf4929d)
- Offline mode that keeps users logged in and restricts functionality to downloaded content when connectivity is lost. (0aa6327f)
- **Global Search**: Search across artists, albums, songs, and playlists (af4a611d)

### Changed
- Embedded the visualizer instead of using a separate page.
- Changed the visualizer to a bar style. (ef4dbe4d)
- Added a universal partial component for tracks. (e0d3201e)
- Album detail page now uses the shared track list template.
- Song page now uses the shared track list template.
- Favorites page now uses the shared track list template.
- Scaled album art for better display. (58ed4a58)
- Plays local versions of songs if already downloaded.
- Displays more privacy-conscious data for account info (less identifiable/doxxing content). (dff385d5)
- Changed app ID to reflect new FOSS group. (d7b7d605)
- Displays subtitle as "**Album - Artist**". (c6fb93c7)
- Navbar now has a glass (blurred) effect. (d0bed757)
- Mini-player now has a glass (blurred) effect. (d0bed757)
- Moved account information into its own file/module. (15f3cbad)
- Added scroll effect for album name and artist in Now Playing. (a1fd171f)
- Downloaded albums now reuse the existing album detail screen.
- Downloaded playlists now reuse the playlist screen.
- Moved the queue to its own .dart file.

### Removed
- Removed **Download** and **Favorite** buttons from track list views. (ec05310e)
- Removed **Display Settings** from the Settings screen. (db2da7aa)
- Removed **Audio Quality** options from the Settings screen. (f400e2bb)
- Removed **Settings** icon from the Library screen. (56556b60)

### Fixed
- Fixed playback of favorites from the dedicated favorites page. (29aaf1ae)
- Fixed screen breakage when overlays were active.
- Fixed background playback issues. (c7dd603f)
- Fixed the download page not displaying properly. (ab25a5f8)
- Fixed downloads getting stuck at 100%.
- Fixed **Cancel Download** button functionality. (7789bd94)
- Fixed **Redo Download** button functionality. (3da9bfc2)

## 4.0.0

### Added
- Navigate to the album's page from the search page. (014ab09c)
- Added a button to remove a playlist. (750fe5e4)
- Added the ability to rename a playlist. (644b7b21)
- Added function to normalise audio. (dce81f7e)
- Added real functionality to the favourite button on the playing screen. (b183a00b)

### Changed
- Show the mini-player on the playlist screen. (f3bf86e2)
- Display the mini-player on the songs page. (bbf5b891)
- Music visualiser now uses the colours from the album art. (4839b78c)

### Fixed
- Fixed playlist screen not showing tracks. (08839e19)
- Fixed next song playing when not open. (ef24dd45)
