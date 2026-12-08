import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Lyrics, lrcPathFor, parseLrc } from './LrcParse';

export { LyricLine, Lyrics, lrcPathFor, parseLrc } from './LrcParse';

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
