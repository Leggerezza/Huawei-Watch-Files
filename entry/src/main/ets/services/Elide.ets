/**
 * Fitting a long file name into a narrow row.
 *
 * A watch row is about 130 vp wide, and names like
 * "Disney Shakira - Zoo (From Zootopia).mp3" are common. Truncating at the end
 * hides exactly the part that identifies the file - its extension - so the middle
 * is elided instead and the tail is always kept.
 *
 * Width is counted in display units, not characters: a CJK glyph is about twice
 * as wide as a Latin one, so counting characters would overflow for Chinese names
 * and waste space for English ones.
 */

/** Rough display width of one character, in half-width units (CJK = 2). */
export function charUnits(ch: string): number {
  const code: number = ch.charCodeAt(0);
  // CJK, kana, hangul and full-width forms all occupy one full-width cell.
  if ((code >= 0x1100 && code <= 0x115F) || (code >= 0x2E80 && code <= 0xA4CF) ||
    (code >= 0xAC00 && code <= 0xD7A3) || (code >= 0xF900 && code <= 0xFAFF) ||
    (code >= 0xFE30 && code <= 0xFE6F) || (code >= 0xFF00 && code <= 0xFF60) ||
    (code >= 0xFFE0 && code <= 0xFFE6)) {
    return 2;
  }
  return 1;
}

/** Display width of a string in half-width units. */
export function textUnits(text: string): number {
  let total: number = 0;
  for (let i = 0; i < text.length; i++) {
    total += charUnits(text.charAt(i));
  }
  return total;
}

/**
 * Shortens `name` to at most `budget` display units, keeping the end.
 *
 * The extension is preserved whenever it fits: the head is cut, an ellipsis is
 * inserted, and the tail follows. If even the tail does not fit, the tail is cut
 * from the start so the extension still survives.
 */
export function elideMiddle(name: string, budget: number): string {
  if (budget <= 0) {
    return '';
  }
  if (textUnits(name) <= budget) {
    return name;
  }
  const ellipsis: string = '…';
  const ellipsisUnits: number = 2; // the ellipsis renders wide

  // How much room the extension is allowed to claim: a third of the budget, and
  // never more than the extension itself.
  let extStart: number = name.lastIndexOf('.');
  if (extStart <= 0 || extStart === name.length - 1) {
    extStart = name.length;
  }
  const ext: string = name.substring(extStart);
  const extUnits: number = textUnits(ext);
  const keepTail: number = Math.min(extUnits + Math.floor(budget / 3), Math.floor(budget / 2));
  const headBudget: number = budget - ellipsisUnits - keepTail;
  if (headBudget < 1) {
    // Not even room for one character plus the tail: cut the tail instead.
    return takeTail(name, budget);
  }
  let head: string = '';
  let used: number = 0;
  for (let i = 0; i < name.length; i++) {
    const u: number = charUnits(name.charAt(i));
    if (used + u > headBudget) {
      break;
    }
    head += name.charAt(i);
    used += u;
  }
  let tail: string = '';
  let tailUsed: number = 0;
  for (let i = name.length - 1; i >= 0; i--) {
    const u: number = charUnits(name.charAt(i));
    if (tailUsed + u > budget - ellipsisUnits - used) {
      break;
    }
    tail = name.charAt(i) + tail;
    tailUsed += u;
  }
  return `${head}${ellipsis}${tail}`;
}

/** Last resort: the widest tail that fits, so the extension is still visible. */
function takeTail(name: string, budget: number): string {
  let tail: string = '';
  let used: number = 0;
  for (let i = name.length - 1; i >= 0; i--) {
    const u: number = charUnits(name.charAt(i));
    if (used + u > budget) {
      break;
    }
    tail = name.charAt(i) + tail;
    used += u;
  }
  return tail;
}
