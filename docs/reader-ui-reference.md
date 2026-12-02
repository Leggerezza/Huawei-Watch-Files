# Reader UI reference: what HongReader does, and what to borrow

Notes taken by driving the third-party reader (`cc.studio97.hongreader_watch`,
v1.24.24271) on the watch. No screenshots are stored here on purpose: the
observations below are enough to design from, and someone else's UI should not be
copied into this repository.

## What it does

**Library → TOC → reading**, three levels.

- TOC is a vertical card list: each chapter is a rounded rectangle with a large
  number on the left and the chapter title on the right, the current one outlined
  in orange. A `1/3` page counter sits at the top.
- The reading screen is edge-to-edge text: book title (orange) and chapter title
  (grey) on the first page of a chapter, then body text only.
- Progress is a small percentage at the bottom centre (`0.00%`, then `1.03%`
  after one page).
- Page turning is a vertical swipe; there is no visible page number and no
  visible control buttons.

## What is worth borrowing

- **Warm dark palette with one accent colour**: near-black brown background, warm
  grey body text, orange only for the book title and the selected TOC card. It
  reads well on OLED and does not glare at night.
- **Card-style TOC with big numerals**: at watch scale, a number plus a title on
  a rounded card is far easier to hit than a thin list row.
- **Chapter heading only on the first page of a chapter**, so the text area is
  not permanently reduced.
- **A single percentage** is enough feedback while reading; it does not compete
  with the text.

## What to avoid

- **Text runs into the curved edge.** Lines at the top and bottom are visibly cut
  by the circle, and the last line collides with the progress label. Our reader
  keeps the body inside the inscribed square for exactly this reason.
- **No page number.** "1.03%" tells you how far you are but not how much is left
  in the current chapter.
- **No way back to the TOC from inside a chapter** was apparent from the reading
  screen; a swipe from the top should not be the only exit.
- Book title and chapter title together eat roughly a quarter of the first
  screen.

## For our EPUB work

The layout lessons map directly onto the plan already written for EPUB support:
a chapter is the unit that gets paginated, the TOC is a card list, and progress
should be `chapter index + offset within chapter` rather than one global
percentage. The existing TXT reader already provides the pagination, crown
handling, font resizing and progress persistence that this reference re-implements
less carefully.

## The second reference set (`other-reader/*.png`)

Twelve screenshots of another watch reader, showing a different, more polished
approach than the app driven above:

- **Home**: book title in orange, then bibliographic line (title, edition,
  author) and a `内容简介` section, with the progress percentage pinned at the
  bottom.
- **Settings**: a curved carousel of rows that follows the crown - each row is a
  pill with `‹ value ›` and a caption underneath (`上方显示时间：显示`,
  `下方显示进度：关闭`, `佩戴阅读优化：左手/右手`, `阅读页侧边距：中等`). The
  rows scale and fade with distance from the centre, so the wheel reads as
  physical.
- **Menu opens on a tap in the middle of the reading screen**, and a crown notch
  gives a haptic tick.

What to take from it:

1. **Centre tap to open the menu** is the right gesture here: swipes are page
   turns, the crown is scrolling, so tap is the only free input left.
2. **A haptic tick per crown notch** turns an invisible wheel into something you
   can feel. `@ohos.vibrator` with `ohos.permission.VIBRATE` (a normal
   permission) is enough for a short tick.
3. **One settings row per concept, value inline, caption below** fits the circle
   far better than a switch list.
4. The curved carousel is a nice touch but is a lot of layout work; a plain
   vertical list with the same row design gets most of the benefit.

## Keeping the watch awake

The request was a background task that re-applies a 20-minute screen-off timeout
every 15 minutes. **The app cannot do that**: `settings.setValue` on
`SCREEN_OFF_TIMEOUT` requires `ohos.permission.MANAGE_SETTINGS`, which is
system-only, and `window.setWindowKeepScreenOn` holds only while our own window
is visible. A continuous task cannot change the system timeout either.

What works is the host side: `tools/Keep-Awake.ps1` re-applies
`power-shell timeout -o 1200000` over hdc every 10 minutes and wakes the screen.
That is the practical way to keep Wi-Fi and hdc alive during a session.

