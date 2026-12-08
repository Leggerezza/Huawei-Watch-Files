/**
 * The reader's page history: which page starts have been visited, and where the
 * reader is among them.
 *
 * This lived as two fields inside the reader component (`starts`, `pageIndex`) and
 * had a real bug once: after reopening at a saved offset the history was [0] with
 * pageIndex 0, so "previous page" was disabled even though the reader was deep in
 * the book. Rebuilding the history up to the saved offset is the fix, and it is a
 * rule worth testing rather than re-deriving.
 *
 * No platform imports.
 */
export class PageHistory {
  private starts: number[] = [0];
  private index: number = 0;

  /** Clears the history and begins at `start`. */
  reset(start: number): void {
    this.starts = [Math.max(0, start)];
    this.index = 0;
  }

  /** Current page start offset. */
  current(): number {
    return this.starts[this.index];
  }

  /** Zero-based page number, for "第 N 页". */
  pageNumber(): number {
    return this.index;
  }

  canBack(): boolean {
    return this.index > 0;
  }

  /** Moves to the next page, recording its start. Returns false at the end. */
  forward(nextStart: number): boolean {
    if (nextStart <= this.current()) {
      return false;
    }
    // Going forward after going back discards the pages that were ahead.
    this.starts = this.starts.slice(0, this.index + 1);
    this.starts.push(nextStart);
    this.index = this.starts.length - 1;
    return true;
  }

  /** Moves one page back, dropping the page that was left. Returns false at the start. */
  back(): boolean {
    if (this.index <= 0) {
      return false;
    }
    this.index -= 1;
    this.starts = this.starts.slice(0, this.index + 1);
    return true;
  }

  /**
   * Rebuilds the history by laying pages out from 0 until the one containing
   * `offset` is reached, and returns that page's start.
   *
   * `layoutNext` is the same paginator the reader uses, so the rebuilt history
   * matches what the user will see.
   */
  rebuild(offset: number, contentLength: number, layoutNext: (start: number) => number): number {
    this.starts = [0];
    this.index = 0;
    const target: number = Math.max(0, Math.min(contentLength, offset));
    let start: number = 0;
    let guard: number = 0;
    // Bound the walk: one page per step, and never more steps than characters.
    while (start < target && guard < contentLength + 1) {
      const next: number = layoutNext(start);
      if (next <= start) {
        break;
      }
      // A page that would start at or past the end is empty; the last page is the
      // one that contains the end, so the walk stops before adding it.
      if (next >= contentLength) {
        break;
      }
      this.starts.push(next);
      this.index = this.starts.length - 1;
      start = next;
      guard += 1;
    }
    // If the walk overshot the target, step back to the page that contains it.
    while (this.index > 0 && this.starts[this.index] > target) {
      this.index -= 1;
    }
    this.starts = this.starts.slice(0, this.index + 1);
    return this.current();
  }

  /** Number of pages discovered so far (not the total in the book). */
  visited(): number {
    return this.starts.length;
  }
}

