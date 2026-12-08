# Device verification backlog

Everything in this file is implemented and compiles; what is missing is evidence
from the watch. Each item says what to do and what "pass" looks like, so the check
takes minutes rather than another investigation.

Keep this list honest: when an item is verified, delete it and put the evidence in
the commit message. A feature listed here is not broken - it is unproven.

## How to run the checks

```
# build and install
powershell -ExecutionPolicy Bypass -File .\Build-Hap.ps1
hdc install -r entry\build\default\outputs\default\entry-default-signed.hap

# screenshot (the mask crops the round display)
hdc shell snapshot_display -f /data/local/tmp/s.jpeg
hdc file recv /data/local/tmp/s.jpeg docs\_s.jpeg
powershell -ExecutionPolicy Bypass -File tools\Circle-Mask.ps1 -In docs\_s.jpeg -Out docs\_s.png
```

The watch address changes on every Wi-Fi reconnect; get it from the watch's
`设置 > WLAN` and `hdc tconn <ip>:<port>`.

## 1. Player

| Check | Pass looks like |
|---|---|
| Cover from an mp3 with ID3 APIC | Player shows the album art, not the letter tile |
| Cover from an .m4a (`covr` atom) | Same |
| Cover from a .flac (PICTURE block) | Same |
| Tag title/artist | Title is the tag's title, not the file name; artist under it |
| Play / pause / prev / next | Each responds within ~1 s |
| Progress drag | Dragging the slider jumps playback to that point |
| Play modes | 顺序 stops at the end of the queue; 单曲 repeats; 随机 never repeats the current track |
| Queue screen | Current track bold, tapping another switches and the counter follows |
| Sleep timer | Menu row counts down `定时 m:ss`; playback stops at zero |
| AVSession | The player menu's 媒体会话： line says 已连接, the watch's media card shows title + cover, and its play/pause/next drive the app |
| AVSession refused | If it says 不可用（<code>）, record the code - it is the platform's answer, not a bug to chase |
| Background playback | Screen off, audio continues; controls still work |
| Long title | Title scrolls (marquee) instead of being cut |
| Video title | The clip name shows under the back button |

## 2. Lists

| Check | Pass looks like |
|---|---|
| Thumbnails | Images bucket shows real previews |
| Thumbnail reuse | Fast scrolling never shows a picture from a neighbouring row |
| Fallback icon | A corrupt image shows the type glyph, never an empty box |
| Long names | Middle ellipsis, extension still visible |
| Grid toggle | `▦` in the header switches to a 3-column wall; `☰` returns |
| Grid inside the circle | No tile is clipped by the round edge |
| Font scale | With the system font at maximum, rows keep their capsule shape |
| Row swipe | Swiping a row left reveals 改名 / 更多 / 删除 |
| 更多 sheet | Opens the file actions; rename, copy to a bucket, move and delete all act on the file you swiped (this was broken once: the sheet resolved its target by a stale index) |
| Multi-select | Long-press starts selection, tap toggles, the header shows 已选 N, delete removes exactly those |
| Multi-select cancel | 取消 clears the marks; long-pressing again also exits |
| Delete animation | The deleted row fades out instead of the list snapping |

## 3. Reader

| Check | Pass looks like |
|---|---|
| Page turn | Crown notch and swipe both turn one page; a tick is felt |
| Last page | The final page is not an empty one (a bug found by the PageHistory tests) |
| Reopen | Closing and reopening resumes at the saved page and **can** turn back |
| Menu | Centre tap opens it; each row's left/right half changes the value |
| EPUB open | Opening an .epub shows text instead of a toast |
| EPUB TOC | 目录 row lists chapters; tapping one jumps there |
| Haptics | Every page turn, menu open/close feels like a detent, not silence |
| Menu header | The menu shows <file name> · <size> so it is clear which document is open |

## 4. Crown

| Check | Pass looks like |
|---|---|
| Direction | Rotating forward moves the list forward (this was inverted once) |
| Step | One notch advances one row; 6 degrees is the current threshold |
| Continuous spin | Holding a spin steps steadily instead of stalling |

## 5. Known limitations (not bugs to fix by accident)

- Embedded album art is read only from the file itself; this SDK exposes no
  albumArt through AVMetadata, which is why the parsers exist.
- `ArcList` has no `edgeEffect`; only the Grid springs.
- AVSession may be refused by this image; every call is guarded, so playback still
  works when it is.


