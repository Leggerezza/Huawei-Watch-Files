# Huawei Watch Files

A file manager that runs on the watch: browse the watch's own storage, view
images, play audio and video, read text and EPUB, and move files to and from a
phone over the LAN. The transfer side is FTP for clients that speak it and a
browser page for phones that do not.

![Watch UI](docs/watch-ui-v2.jpeg)

## Status

- Device: HUAWEI WATCH 5 (`RTS-AL00`), OpenHarmony 6.1.0.125, API 23
- Package: `io.github.leggerezza.files`
- SDK: target 26.0.0, compatible 6.1.0(23)
- Builds, signs and installs on the watch
- FTP: 65 protocol checks pass on the device
- HTTP: 22 protocol checks pass on the device
- Encrypted channel: 11 crypto checks pass (`tools/Test-Enc.ps1`)
- Logic: 17 suites, 428 checks, run without a device (`tools/Run-LogicTests.ps1`)
- Browser flow verified against the watch in a real Chrome instance (login, list, upload, download, delete)

```
FTP   wrong password rejected, 8 MB up 1.5 MB/s, down 3.7 MB/s, SHA-256 equal
HTTP  401 without session, login, upload, download + Range, mkdir/rename/delete
```

What is implemented but **not yet verified on the device** is listed, item by
item, in [docs/verification-backlog.md](docs/verification-backlog.md). That list
is the honest boundary: everything else below has been seen working on the watch.

## The app on the watch

Four browsing tabs and one settings tab, all inside the round display (233x233
vp, 330 px inscribed square).

| Tab | What it does |
| --- | --- |
| 分类 | Six buckets (Images, Videos, Audio, Documents, Archives, Others) with counts and sizes |
| 目录 | The real tree, with upload/rename/copy/move/delete and folder creation |
| 最近 | Everything sorted by name, newest uploads first in practice |
| 服务 | Server state, IP, `http://ip:port`, access code, start/stop, link to 设置 |
| 设置 | Background keep-alive, FTP on/off, the log, and 清空日志 |

- **Rows** are capsule-shaped (90% width, `#262626`, 16 fp title / 14 fp meta),
  styled after the official watch list in Huawei's MusicHome sample.
- **Thumbnails** decode only when the row becomes visible, at 96 px, through a
  small LRU; a failed decode falls back to the file-type glyph.
- **Long names** are elided in the middle so the extension survives.
- **Grid mode** (folder view, `▦` in the header) is a three-column thumbnail wall
  rendered through `LazyForEach`.
- **Multi-select**: long-press a row to start, tap to toggle, delete in one go.
- **Rows swipe** to reveal 改名 / 更多 / 删除; the sheet behind 更多 holds rename,
  copy to another bucket, move and delete.

## Player

- Play, pause, previous, next; a drag-to-seek progress Slider; elapsed and total
  time; the sleep timer shows `定时 mm:ss` and counts down on the player itself.
- Queue: the 歌单 screen lists every track in the folder, highlights the current
  one, and switching tracks there keeps mode and position bookkeeping.
- Modes: 顺序 (stops at the end of the queue when a track finishes, wraps on a
  manual skip), 单曲 (repeats), 随机 (never repeats the track that just played;
  `back` walks the shuffle history).
- Tags: title, artist, album and duration come from `AVMetadataExtractor`.
- Cover art: a `cover.jpg`/`folder.jpg` next to the track, otherwise the art
  embedded in the file itself - ID3v2 APIC for mp3, `ilst/covr` for m4a/mp4,
  the PICTURE block for flac. With none of those, a letter tile.
- `AVSession` is created, kept in step with playback state, loop mode and
  position, and its transport buttons drive the player. Whether the watch grants
  a session is shown in the player's menu (`媒体会话：…`), because it is not
  something the app can decide.
- An undecodable file advances to the next track instead of stopping on an error.

## Reader

- Text is paginated by display width (a CJK glyph counts double), with font size,
  line spacing and side margin adjustable in the centre-tap menu.
- The body square is 156 vp inside the 165 vp inscribed square.
- EPUB: unpacked and flattened to text, with a 目录 screen listing chapters and
  jumping to them.
- Feedback: every page turn, menu open and close gives one short haptic tick
  (`haptic.clock.timer`, the platform's own detent).
- Reading position and font size are saved per file and restored on reopen.

## Access modes

| Mode | Who it suits | Sniffing on the LAN |
| --- | --- | --- |
| Plain HTTP (`/`) | any browser, zero setup | readable |
| Encrypted HTTP (`/enc`) | modern browser, one extra field | ciphertext only |
| FTP | Windows Explorer, FileZilla | readable |

`/enc` uses AES-256-GCM with a key derived from the one-time access code
(PBKDF2-SHA256, 150k iterations, a fresh salt per session) and carries every
file operation - browse, upload, download, delete, rename, mkdir - as encrypted
frames. The crypto is the audited `@noble/ciphers` + `@noble/hashes` bundle
shipped inside the app; nothing is fetched from a CDN and `crypto.subtle` is not
used, because it does not exist on an http origin.

**What it does and does not do:** it protects file names and contents from a
passive listener on the LAN. It does **not** protect against an attacker who can
modify the page itself while it is served over HTTP - that needs TLS, which this
watch cannot serve (see `docs/encryption-options.md`). It is not HTTPS.

## The FTP root is the app sandbox

Wearables give third-party apps no public directory. Checked from inside the app
(`hilog` tag `WatchFtp`):

| Path | Result |
| --- | --- |
| `/storage/media` | missing |
| `/storage/media/100/local/files` | missing |
| `/mnt/share` | missing |
| `/mnt/hmdfs` | accessible, distributed FS mount, not a user directory |
| `/data/storage/el1/bundle` | accessible, own read-only install directory |
| `/data/storage/el2/base/haps/entry/files` | accessible, used as the root |

The root is `context.filesDir`. Files are removed together with the app. They
cannot be written to the watch's gallery or Downloads, because there is nothing to
write to; that part has to happen on the phone.

## Credentials

Generated on every start and shown on the watch face.

- user: 4 lowercase letters, alphabet skips `i l o`
- password: 6 characters, `a-z` without `i l o` plus `2-9` without `0 1`
- control port is random too, 30000-59999, new one on every start
- 3 wrong `PASS` on one connection: `421` and the connection closes
- 20 wrong `PASS` within 60 seconds, from any address: logins refused for 30 seconds
- the server never shuts itself down, so a stranger cannot kill it by guessing
- `USER` always gets `331`, so it does not confirm the account name
- the password is never logged
- before login only `USER PASS QUIT FEAT SYST NOOP` are answered

Key space is 24^4 * 31^6, about 2.9e14. That keeps port scanners and people who
stumble onto the URL out. It does not stop packet capture, because FTP sends
credentials in clear text. If that is the threat you care about, FTP is the wrong
protocol. Why not FTPS, HTTPS or WebDAV: [docs/protocol-assessment.md](docs/protocol-assessment.md).

## FTP commands

`USER PASS SYST FEAT OPTS PWD CWD CDUP TYPE MODE STRU PASV EPSV LIST NLST MLSD MLST RETR STOR APPE REST SIZE MDTM DELE MKD RMD RNFR RNTO NOOP ABOR STAT ALLO QUIT`

- passive mode only: `PASV` (227) and `EPSV` (229); `PORT` and `EPRT` get `502`
- client paths are normalised and `..` is clamped at the virtual root
- commands on one connection run in order, so a transfer cannot interleave with
  the next command

## Storage layout

Six buckets live at the root: `Images`, `Videos`, `Audio`, `Documents`,
`Archives`, `Others`. They always exist, so the browser has a stable layout.

Filing is a policy, not a filesystem rule:

- **HTTP** uploads that land directly in the root are moved into their bucket,
  and the JSON reply names the final path.
- **FTP** uploads are never moved. A client that names a path must be able to
  find the file at that path afterwards; silently relocating it breaks `SIZE`,
  `RETR` and resume.

Type detection is extension first, magic bytes only when the name has no useful
extension. Details: [docs/storage-layout.md](docs/storage-layout.md). The
extension-to-bucket table is unit tested (`tools/classifier.test.ts`).

## Background execution

Two different things, often confused:

- **Continuous task.** The app asks for `DATA_TRANSFER` when it starts serving and
  this watch refuses it (`BusinessError 9800005`), so transfers work while the
  page is on screen and the process can be reaped afterwards. Audio asks for
  `AUDIO_PLAYBACK`, which *is* granted - and on its own it is not enough: measured
  on the watch, the process is dozed and frozen about two seconds after the page
  hides, with the audio server reporting `hasBackgroundTask: 1, hasSession: 1` and
  then `isFreeze: 1`. Playback therefore stops when the screen goes off. The task
  is still requested: the request is harmless, and a build that honours it keeps
  playing.
- **Deep sleep.** Once the screen is off and there is no traffic, the watch drops
  off Wi-Fi entirely (no ping) until it is woken. That is a radio power policy and
  is not controllable from the app.

## Tests

### Logic (no device)

`tools/Run-LogicTests.ps1` runs 17 suites / 428 checks under Node's type stripping against the
same source files the app compiles - the modules involved import nothing from
`@kit`:

| Suite | Covers |
| --- | --- |
| queue | play modes, shuffle history, end of queue |
| lrc | lyric parsing, timestamps, name pairing |
| metadata | extension/type detection, magic bytes, playability policy |
| paginator | page layout, every character covered once, progress |
| format | clock and size strings |
| vfspath | path traversal, normalisation |
| escape | HTML and inline-script escaping |
| elide | middle elision of long names |
| datasource | LazyForEach listener contract |
| epubtext | XHTML flattening, entities, hrefs |
| epubopf | package parsing, spine order over manifest order |
| pagehistory | page navigation, rebuild from a saved offset |
| id3cover | ID3v2.2/2.3/2.4 APIC extraction |
| mp4cover | `ilst/covr` extraction |
| flaccover | FLAC PICTURE block |
| classifier | extension to bucket table |
| uploadname | hostile upload names |

### Device

`Test-Ftp-Suite.ps1` speaks FTP over a raw control connection and hand-built
passive data channels: 65 checks covering the pre-auth gate, credential
handling, traversal clamping, unicode names, SIZE/MDTM/MLSD, APPE, REST resume,
directory semantics, rename, an 8 MB transfer compared by SHA-256, two concurrent
clients, and the client-path policy.

`Test-Http.ps1` drives the browser service with curl and a cookie jar: 22 checks
covering the 401 gate, login, CSRF (a forged token must get 403), upload/download
with SHA-256, Range, mkdir/rename/delete, traversal and chunked-body rejection.

`tools/Test-Enc.ps1` drives the encrypted channel: handshake, key derivation, a
tampered frame, nonce reuse, sequence regression, chunked upload/download and a
SHA-256 round trip (11 checks).

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Run-LogicTests.ps1
powershell -ExecutionPolicy Bypass -File .\Test-Ftp-Suite.ps1 -WatchIp <ip> -Port <ftp> -User <u> -Pass <p> -LargeMb 8
powershell -ExecutionPolicy Bypass -File .\Test-Http.ps1 -WatchIp <ip> -Port <http> -Code <code>
powershell -ExecutionPolicy Bypass -File .\tools\Test-Enc.ps1 -WatchIp <ip> -Port <http> -Code <code>
```

Last device run: FTP 65/65, HTTP 22/22, Enc 11/11. 8 MB over FTP: 1.5 MB/s up,
3.7 MB/s down, SHA-256 equal.

## Build, install

```powershell
powershell -ExecutionPolicy Bypass -File .\Build-Hap.ps1
powershell -ExecutionPolicy Bypass -File .\Deploy-Hap.ps1 -Device <ip:port>
```

Ports and credentials change on every start. Both are printed by hilog, except the
HTTP access code which is on the watch face only:

```powershell
hdc -t <serial> shell "hilog -x | grep -E 'WatchFtp|WatchHttp' | grep listening"
```

Signing uses DevEco automatic signing. `build-profile.json5` holds the resulting
config with encrypted, machine-bound passwords; on another machine, turn automatic
signing on again. Debug certificates last 14 days - when one expires the build
fails in the signing task (not in ArkTS); see [docs/signing.md](docs/signing.md).

## Layout

```
entry/src/main/ets/pages/Index.ets              the UI: five tabs, overlays, lifecycle
entry/src/main/ets/components/AudioViewer.ets   player, queue screen, lyrics
entry/src/main/ets/components/TextReader.ets    reader, menu, EPUB chapters
entry/src/main/ets/components/{Image,Video}Viewer.ets
entry/src/main/ets/components/Thumb.ets         lazy thumbnail
entry/src/main/ets/services/                    see below
```

Services are split so the parts worth testing do not need a device:

| Group | Files |
| --- | --- |
| Transfer | `HttpServer`, `FtpServer`, `EncChannel`, `EncStoreOps`, `UploadName`, `ClassifierRules`, `WebUi`, `Escape`, `VfsPath` |
| Files | `FsStore`, `FileListView`, `FileSort`, `FileDataSource`, `Classifier`, `Metadata` |
| Player | `AudioPlayer`, `PlaybackQueue`, `TrackMeta`, `Id3Cover`, `Mp4Cover`, `FlacCover`, `AvSessionBridge`, `Lrc`, `LrcParse` |
| Reader | `Paginator`, `PageHistory`, `ReadingProgress`, `Epub`, `EpubText`, `EpubOpf` |
| UI helpers | `Format`, `Elide`, `MediaCache`, `ThumbCache` |

`docs/` holds the audits, designs and reports; `tools/` the build, test and
analysis scripts.

## Not done

- Verified on the device: see [docs/verification-backlog.md](docs/verification-backlog.md).
  Notably the crown (direction, step, tick), AVSession's media card, grid layout,
  EPUB chapters and the cover parsers are implemented but unproven on hardware.
- No WebDAV, no HTTPS/FTPS (both impossible on this image, see the docs).
- No playback of codecs the watch cannot decode; the capability report is in
  `docs/video-playback.md`.
- UI strings are Chinese.

## Windows note

Windows 11 turns the mobile hotspot off when no device has been connected for a
while. The watch then sleeps, cannot rejoin, and hdc stays offline until the
hotspot is back. `tools/Start-Hotspot.ps1` starts it through the WinRT tethering
API.

## License

GPL-3.0; see `LICENSE`. Third-party components and design references are recorded
in `THIRD-PARTY-NOTICES.md`.




