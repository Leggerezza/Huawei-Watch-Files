# Verification status

Last device session: 2026-12-09, watch at `192.168.137.95:43681`.

Two sections: what has been seen working on the watch, and what has not. Nothing
moves from the second list to the first without a screenshot.

## Verified on the device

### Lists

| Check | Evidence |
|---|---|
| Thumbnails in a row | Images bucket: real previews, meta reads `JPG · 1.4 MB` |
| Grid mode | `▦` in the header switches to a three-column wall; tiles uniform, inside the circle, clear of the header |
| Grid toggle back | `☰` returns to the row list |
| Swipe actions | Swiping a row left reveals 改名 / 更多 / 删除 |
| Action sheet target | 更多 opens 文件操作 naming the file that was swiped (this used to resolve a stale index) |
| Multi-select, grid | Long-press a tile: green border, header shows `已选 1` with 删除 / 取消 |
| Multi-select, list | Long-press a row: green row, `✓` marker, other rows show `○` |
| Delete confirmation | 删除 shows `删除所选 / 将删除 1 项，此操作不可撤销 / 取消 / 删除`; cancelled without deleting |
| Delete from a swipe | 删除 on the swipe actions names that file (`0-broken.jpg`, 27 B), and after confirming the file is gone from the folder and the list shows the next item |
| Long names | Middle elision keeps the tail: `the-advent…ry…`, extension in the meta line |
| Fallback icon for a corrupt image | A 27-byte text file uploaded as `0-broken.jpg` shows the image-type glyph in both the row and the grid tile - no empty box, no spinner |

### Player

| Check | Evidence |
|---|---|
| Playback | 画心-张靓颖.mp3 plays, position advances, `0:05 / 7:12` |
| Track counter | `2/11` follows the track |
| Cover fallback | Letter tile when the file has no art and no sibling image |
| Menu | 设置, 音量 80% −/+, 定时关闭, 播放模式, 歌单, 返回 |
| AVSession | Menu reads **媒体会话：已连接** - the watch grants the session |
| Sleep timer | Menu shows `定时 14:57` counting down |
| Queue screen | 歌单 lists 12 tracks, current one bold, others grey, long names elided |
| Play modes cycle | 播放模式 steps 顺序 -> 单曲 -> 随机 on each tap |
| Seek by drag | Dragging the bar to about half jumped playback to `3:45 / 7:12`, which is that fraction of the track |
| Embedded cover, mp3 ID3 APIC | A track whose only artwork is in its tag shows that artwork, not the letter tile |
| Embedded cover, flac PICTURE | `0-full.flac` (built by `tools/make-covered-flac.mjs`) shows the tag's artwork, with the file's own tags `Free Loop / Daniel Powter` and `3:48` |
| Embedded cover, m4a covr | `0-covr.m4a` (built by `tools/make-covered-m4a.mjs`) shows the `covr` artwork, with the file's own tags `芒种 / 音阙诗听` and `3:36` |
| Tags on first open | The title and artist appear the first time a track is opened (this needed a fix: metadata used to load only on a track switch) |
| Undecodable file | A 400 KB truncation of a flac fails to decode and the player advances to the next track instead of stopping |
| Background playback | hilog shows `audioPlayback background task granted` |

### Video

| Check | Evidence |
|---|---|
| Playback | An mp4 in the Videos bucket renders its picture, with `0:00 / 0:06` and `2/2` |
| Clip title | The name shows under the back button |
| Side buttons | Prev/next ears are drawn on both sides of the picture |

### Reader

| Check | Evidence |
|---|---|
| EPUB opens | `the-advent…finn.epub` (884.9 KB) opens to page 1 instead of a toast |
| Reader menu header | Shows `the-adv…finn.epub · 884.9 KB` |
| EPUB table of contents | 目录（1）opens a chapter list; this book has a single spine item |
| Page footer | `第 1 页 · 1%` |

### Transfer

| Check | Evidence |
|---|---|
| Encrypted upload, 6.7 MB | Full suite 11/11 after the body-buffer fix; before it the app died of a JS OOM |
| Encrypted upload, 23.9 MB | Same suite 11/11; the file lands intact and plays |

## Not yet verified

| Check | Why not | How to check |
|---|---|---|
| Crown: scroll, tick, direction | Rotary input cannot be injected over hdc (`uinput` has touch, mouse, touchpad and stylus only) | Turn the crown on 分类 and 目录; expect one row per notch, a tick each, forward = down the list |
| Embedded cover art, m4a `covr` | done - see the player table | - |
| Background playback with the screen off | **Measured: it does not work.** The process is dozed and frozen ~2 s after the page hides even though the audio server reports `hasBackgroundTask: 1, hasSession: 1` | Nothing to verify - recorded as a platform limit in the README |
| Long-run stability of the grid | Two runs. 18-image folder: PSS 69.0 -> 70.4 -> 75.1 MB over 48 swipes, arkts allocation 8.2 -> 22.1 -> 24.8 MB. 30-image folder: PSS 71.1 -> 77.7 -> 82.5 MB over 40 swipes, while the arkts allocation stayed flat at 12.8 -> 11.7 -> 11.4 MB. Thumbnails stayed attached to their own rows in both. The flat heap on the second run says the earlier growth was garbage the runtime had not collected yet; the PSS creep is native, and was not attributed | A folder with several hundred images, watching PSS |

## Known limitations (not bugs)

- `ArcList` has no `edgeEffect`; only the Grid springs.
- The reader's EPUB chapters come from the spine; a book with one spine item shows
  one entry, which is correct but looks sparse.
- A truncated or corrupt audio file is skipped rather than reported, by design
  (`skipGuard` stops a folder of broken files from looping).
- Chinese UI strings only.
