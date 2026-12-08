/**
 * User-facing number formatting, shared by the watch UI and the web page.
 *
 * Kept free of platform imports so the exact strings the user sees can be tested
 * off-device. There used to be two copies of fmtSize (the page and the web UI)
 * which is how one of them lost its negative-size guard.
 */

/** Clock for a media position: `m:ss`, or `h:mm:ss` past an hour. */
export function fmtClock(ms: number): string {
  if (!(ms > 0)) {
    return '0:00';
  }
  const total: number = Math.floor(ms / 1000);
  const h: number = Math.floor(total / 3600);
  const m: number = Math.floor((total % 3600) / 60);
  const s: number = total % 60;
  const ss: string = s < 10 ? `0${s}` : `${s}`;
  if (h > 0) {
    const mm: string = m < 10 ? `0${m}` : `${m}`;
    return `${h}:${mm}:${ss}`;
  }
  return `${m}:${ss}`;
}

/** Human size: 999 B, 1.5 KB, 25.0 MB, 1.25 GB. Negative sizes are unknown. */
export function fmtSize(bytes: number): string {
  if (bytes < 0) {
    return '?';
  }
  if (bytes < 1024) {
    return `${bytes} B`;
  }
  if (bytes < 1024 * 1024) {
    return `${(bytes / 1024).toFixed(1)} KB`;
  }
  if (bytes < 1024 * 1024 * 1024) {
    return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
  }
  return `${(bytes / 1024 / 1024 / 1024).toFixed(2)} GB`;
}
