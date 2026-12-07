import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** One timed line of an .lrc file. */
export class LyricLine {
  timeMs: number = 0;
  text: string = '';
}

/**
 * LRC support.
 *
 * A track and its lyrics are paired purely by name: `song.mp3` looks for
 * `song.lrc` in the same directory. They can arrive separately - uploading one
 * then the other is the normal case - because the pairing is resolved when the
 * track is opened, not when it is transferred.
 */
export class Lyrics {
  lines: LyricLine[] = [];
  ok: boolean = false;
  /** True when an .lrc file actually exists, even if it has no timed lines. */
  found: boolean = false;
  path: string = '';

  /** Index of the line that should be highlighted at `timeMs`, or -1. */
  indexAt(timeMs: number): number {
    let lo: number = 0;
    let hi: number = this.lines.length - 1;
    let found: number = -1;
    while (lo <= hi) {
      const mid: number = (lo + hi) >> 1;
      if (this.lines[mid].timeMs <= timeMs) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }
}

/** `song.mp3` -> `song.lrc`, in the same directory. */
export function lrcPathFor(audioPath: string): string {
  const dot: number = audioPath.lastIndexOf('.');
  if (dot < 0) {
    return `${audioPath}.lrc`;
  }
  return `${audioPath.substring(0, dot)}.lrc`;
}

function parseTag(ms: number, text: string, out: LyricLine[]): void {
  if (text.length === 0) {
    return;
  }
  const line: LyricLine = new LyricLine();
  line.timeMs = ms;
  line.text = text;
  out.push(line);
}

/** Parses `[mm:ss.xx]text`, allowing several timestamps on one line. */
export function parseLrc(text: string): Lyrics {
  const lyrics: Lyrics = new Lyrics();
  const raw: string[] = text.replace(/\r\n?/g, '\n').split('\n');
  const re: RegExp = /\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]/g;
  for (let i = 0; i < raw.length; i++) {
    const line: string = raw[i];
    const stamps: number[] = [];
    let m: RegExpExecArray | null = re.exec(line);
    let consumed: number = 0;
    while (m !== null) {
      const min: number = Number.parseInt(m[1], 10);
      const sec: number = Number.parseInt(m[2], 10);
      const fracRaw: string = m[3] === undefined ? '0' : m[3];
      let frac: number = Number.parseInt(fracRaw, 10);
      // [mm:ss.x] is tenths, [mm:ss.xx] hundredths, [mm:ss.xxx] millis
      if (fracRaw.length === 1) {
        frac = frac * 100;
      } else if (fracRaw.length === 2) {
        frac = frac * 10;
      }
      stamps.push(min * 60000 + sec * 1000 + frac);
      consumed = m.index + m[0].length;
      m = re.exec(line);
    }
    if (stamps.length === 0) {
      continue;
    }
    const body: string = line.substring(consumed).trim();
    for (let k = 0; k < stamps.length; k++) {
      parseTag(stamps[k], body, lyrics.lines);
    }
  }
  lyrics.lines.sort((a: LyricLine, b: LyricLine): number => a.timeMs - b.timeMs);
  lyrics.ok = lyrics.lines.length > 0;
  return lyrics;
}

/** Loads the .lrc that sits next to `audioPath`, if there is one. */
export function loadLyrics(audioPath: string): Lyrics {
  const path: string = lrcPathFor(audioPath);
  const lyrics: Lyrics = new Lyrics();
  lyrics.path = path;
  let file: fs.File | null = null;
  try {
    if (!fs.accessSync(path)) {
      return lyrics;
    }
    lyrics.found = true;
    file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const size: number = fs.statSync(path).size;
    const buf: ArrayBuffer = new ArrayBuffer(size);
    const n: number = fs.readSync(file.fd, buf, { offset: 0, length: size });
    const text: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf).slice(0, n));
    const parsed: Lyrics = parseLrc(text);
    parsed.path = path;
    parsed.found = true;
    hilog.info(0x0100, 'WatchLyrics', 'loaded %{public}d lines from %{public}s', parsed.lines.length, path);
    return parsed;
  } catch (e) {
    hilog.warn(0x0100, 'WatchLyrics', 'load failed %{public}s', `${(e as Error).message}`);
    return lyrics;
  } finally {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }
}

