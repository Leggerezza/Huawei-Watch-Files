/**
 * Text pagination, kept free of ArkUI so it can be tested outside the watch.
 *
 * The reader walks the text counting column units rather than characters: a CJK
 * glyph is nearly 1.5 times as wide as a Latin one, so a fixed character count
 * would leave ragged pages. Widths are per character, the page is a square in vp,
 * and the layout has to be deterministic for the saved offset to land on the same
 * page after a restart.
 */
export class PageSlice {
  text: string = '';
  next: number = 0;
}

export class PageLayout {
  /** Page square in vp (the reader's body). */
  bodyVp: number = 156;
  /** Extra space reserved on both sides, in vp. */
  sidePad: number = 0;
  /** Font size in vp; one CJK glyph is roughly one unit. */
  fontSize: number = 13;
  /** Line height as a multiple of the font size. */
  lineGap: number = 1.55;
}

/** How many "column units" a character occupies: CJK 1, Latin ~0.68. */
export function unitsOf(ch: string): number {
  const code: number = ch.charCodeAt(0);
  if (code >= 0x2E80) {
    return 1;
  }
  if (ch === ' ') {
    return 0.35;
  }
  return 0.68;
}

/**
 * Lays out one page starting at `start`.
 *
 * Backs up to the last newline when one is close enough, so a line is rarely cut
 * in half; the 0.6 factor keeps a page from becoming half empty just because a
 * newline happened early in it.
 */
export function layoutPage(content: string, start: number, layout: PageLayout): PageSlice {
  const out: PageSlice = new PageSlice();
  if (start >= content.length) {
    out.text = '';
    out.next = content.length;
    return out;
  }
  const usable: number = layout.bodyVp - 8 - layout.sidePad * 2;
  const perLineUnits: number = Math.max(4, usable / layout.fontSize);
  const lineHeight: number = layout.fontSize * layout.lineGap;
  const maxLines: number = Math.max(1, Math.floor((layout.bodyVp - 8) / lineHeight));
  let units: number = 0;
  let lines: number = 1;
  let i: number = start;
  let lastBreak: number = start;
  while (i < content.length) {
    const ch: string = content.charAt(i);
    if (ch === '\n') {
      lines += 1;
      units = 0;
      i += 1;
      lastBreak = i;
      if (lines > maxLines) {
        break;
      }
      continue;
    }
    const u: number = unitsOf(ch);
    if (units + u > perLineUnits) {
      lines += 1;
      units = 0;
      lastBreak = i;
      if (lines > maxLines) {
        break;
      }
    }
    units += u;
    i += 1;
  }
  let end: number = i;
  if (end < content.length && lastBreak > start + (end - start) * 0.6) {
    end = lastBreak;
  }
  out.text = content.substring(start, end);
  out.next = end;
  return out;
}

/**
 * Progress of a page that ends at `next`, as 0..100.
 *
 * Measured from the end of the page, not its start: measuring from the start
 * meant the final page reported 99% and 100% could never appear.
 */
export function progressFor(contentLength: number, next: number): number {
  if (contentLength === 0) {
    return 0;
  }
  if (next >= contentLength) {
    return 100;
  }
  return Math.max(1, Math.min(99, Math.floor((next * 100) / contentLength)));
}
