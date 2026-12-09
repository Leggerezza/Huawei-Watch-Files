# Verification status

Last device session: 2026-12-09, watch at `192.168.137.95:43681`, build
`entry-default-signed.hap` 1.36 MB.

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
| Long names | Middle elision keeps the tail: `the-advent…ry…`, extension in the meta line |

### Player

| Check | Evidence |
|---|---|
| Playback | 画心-张靓颖.mp3 plays, position advances, `0:05 / 7:12` |
| Track counter | `2/11` follows the track |
| Cover fallback | Letter tile when the file has no art and no sibling image |
| Menu | 设置, 音量 80% −/+, 定时关闭, 播放模式, 歌单, 返回 |
| AVSession | Menu reads **媒体会话：已连接** - the watch grants the session |
| Sleep timer | Menu shows `定时 14:57` counting down |
| Queue screen | 歌单 lists 11 tracks, current one bold, others grey, long names elided |

### Reader

| Check | Evidence |
|---|---|
| EPUB opens | `the-advent…finn.epub` (884.9 KB) opens to page 1 instead of a toast |
| Reader menu header | Shows `the-adv…finn.epub · 884.9 KB` |
| EPUB table of contents | 目录（1）opens a chapter list; this book has a single spine item |
| Page footer | `第 1 页 · 1%` |

## Not yet verified

| Check | Why not | How to check |
|---|---|---|
| Crown: scroll, tick, direction | Rotary input cannot be injected over hdc | Turn the crown on 分类 and 目录; expect one row per notch, a tick each, forward = down the list |
| Embedded cover art (mp3 ID3 / m4a covr / flac PICTURE) | No file on the watch carries art | Upload one of each from `F:\User\Music\音乐` and open it |
| Video playback and the clip title | Not exercised this session | Open the Videos bucket and play a clip; the name shows under the back button |
| Background playback with the screen off | Needs a long observation | Play a track, let the screen go off, confirm audio continues |
| Long-run stability of the grid | Only a short scroll was done | Scroll a large Images folder quickly |

## Known limitations (not bugs)

- `ArcList` has no `edgeEffect`; only the Grid springs.
- `AVSession` is granted on this watch, but its media card was not inspected.
- Embedded album art is read from the file only; this SDK exposes no albumArt
  through `AVMetadata`, which is why the format parsers exist.
- The reader's EPUB chapters come from the spine; a book with one spine item
  shows one entry, which is correct but looks sparse.
