/**
 * File names arriving over the encrypted upload channel.
 *
 * Two different rules, for two different reasons:
 *   - a name that will become a real file is REJECTED when it contains a
 *     separator or a reserved character, because silently rewriting it would
 *     create a file the client cannot find again;
 *   - the staging file (`.upl-<name>`) cannot reject, since it must be written
 *     before the final name is known, so it substitutes instead.
 *
 * Both are pure and both are security boundaries: a name like `../../etc/x` must
 * never reach the filesystem. Kept import-free so they can be tested.
 */

/** Reserved characters plus both separators; any of them makes a name unusable. */
function isReserved(ch: string): boolean {
  return ch === '\\' || ch === '/' || ch === ':' || ch === '*' || ch === '?' ||
    ch === '"' || ch === '<' || ch === '>' || ch === '|';
}

/**
 * The name as it may be created on disk, or '' when it must be refused.
 * Control characters are refused as well: they survive a filesystem but break
 * every listing that later tries to show the file.
 */
export function cleanUploadName(name: string): string {
  const trimmed: string = name.trim();
  if (trimmed.length === 0 || trimmed === '.' || trimmed === '..') {
    return '';
  }
  for (let i = 0; i < trimmed.length; i++) {
    const ch: string = trimmed.charAt(i);
    if (isReserved(ch)) {
      return '';
    }
    const code: number = ch.charCodeAt(0);
    if (code < 32 || code === 127) {
      return '';
    }
  }
  return trimmed;
}

/**
 * The staging name for a chunked upload, prefixed with `.upl-`.
 * Reserved characters become '_' and a leading dot is refused (it would both hide
 * the file and collide with the staging prefix).
 */
export function stageFileName(name: string): string {
  let safe: string = '';
  for (let i = 0; i < name.length; i++) {
    const ch: string = name.charAt(i);
    safe += isReserved(ch) ? '_' : ch;
  }
  safe = safe.trim();
  if (safe.length === 0 || safe.startsWith('.')) {
    return '';
  }
  return safe;
}
