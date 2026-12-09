import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Id3Picture, findId3Picture } from './Id3Cover';
import { Mp4Picture, findMp4Picture } from './Mp4Cover';
import { FlacPicture, findFlacPicture } from './FlacCover';

/**
 * Track metadata, read from the file itself rather than from its name.
 *
 * Title/artist/album/duration come from AVMetadataExtractor. This SDK exposes no
 * album art in AVMetadata (no albumArt field, no fetchAlbumArt), so the cover is
 * looked up next to the track - cover.jpg / folder.jpg / album.jpg / <name>.jpg -
 * which is how local libraries usually ship it. When there is none the UI falls
 * back to a letter tile, never to a broken image.
 */
export class TrackMeta {
  title: string = '';
  artist: string = '';
  album: string = '';
  durationMs: number = 0;
  /** null when the file carries nothing usable; the view then draws a tile. */
  cover: image.PixelMap | null = null;

  /** A short label for the letter tile. */
  initial(): string {
    const source: string = this.title.length > 0 ? this.title : this.artist;
    if (source.length === 0) {
      return '♪';
    }
    return source.substring(0, 1).toUpperCase();
  }
}

const COVER_NAMES: string[] = ['cover', 'folder', 'album', 'front', 'artwork'];

/** Bounded cache: 32 entries is more than a queue ever needs at once. */
const CACHE_LIMIT: number = 32;
const cache: Map<string, TrackMeta> = new Map<string, TrackMeta>();
const order: string[] = [];

function remember(path: string, meta: TrackMeta): void {
  if (cache.has(path)) {
    return;
  }
  cache.set(path, meta);
  order.push(path);
  while (order.length > CACHE_LIMIT) {
    const oldest: string = order.shift() as string;
    const dead: TrackMeta | undefined = cache.get(oldest);
    cache.delete(oldest);
    if (dead !== undefined && dead.cover !== null) {
      try {
        dead.cover.release();
      } catch (e) {
      }
    }
  }
}

/** Album art shipped next to the audio file, if any. */
async function siblingCover(realPath: string): Promise<image.PixelMap | null> {
  const slash: number = realPath.lastIndexOf('/');
  if (slash <= 0) {
    return null;
  }
  const dir: string = realPath.substring(0, slash);
  const base: string = realPath.substring(slash + 1);
  const dot: number = base.lastIndexOf('.');
  const stem: string = dot > 0 ? base.substring(0, dot) : base;
  const candidates: string[] = [];
  for (let i = 0; i < COVER_NAMES.length; i++) {
    candidates.push(`${dir}/${COVER_NAMES[i]}.jpg`);
    candidates.push(`${dir}/${COVER_NAMES[i]}.png`);
  }
  candidates.push(`${dir}/${stem}.jpg`);
  candidates.push(`${dir}/${stem}.png`);
  for (let i = 0; i < candidates.length; i++) {
    const path: string = candidates[i];
    try {
      fs.accessSync(path);
    } catch (e) {
      continue;
    }
    try {
      const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const source: image.ImageSource = image.createImageSource(file.fd);
      // Decoded small: a cover is drawn at 40 vp, so decoding the original would
      // cost megabytes for nothing.
      const pixel: image.PixelMap = await source.createPixelMap({
        desiredSize: { width: 96, height: 96 }
      });
      await source.release();
      fs.closeSync(file);
      return pixel;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchMeta', 'cover %{public}s failed: %{public}s', path, err.message);
    }
  }
  return null;
}

/** Cover art carried inside an ID3v2 tag, if the file has one. */
async function embeddedCover(realPath: string): Promise<image.PixelMap | null> {
  const HEAD: number = 512 * 1024;
  let file: fs.File | null = null;
  try {
    file = fs.openSync(realPath, fs.OpenMode.READ_ONLY);
    const buf: ArrayBuffer = new ArrayBuffer(HEAD);
    const n: number = fs.readSync(file.fd, buf, { offset: 0, length: HEAD });
    if (n < 10) {
      return null;
    }
    const bytes: Uint8Array = new Uint8Array(buf).slice(0, n);
    const ext: string = realPath.substring(realPath.lastIndexOf('.') + 1).toLowerCase();
    let start: number = 0;
    let length: number = 0;
    if (ext === 'm4a' || ext === 'm4b' || ext === 'mp4') {
      // iTunes-style containers keep the art in an ilst/covr atom.
      const mp4: Mp4Picture | null = findMp4Picture(bytes);
      if (mp4 !== null) {
        start = mp4.dataStart;
        length = mp4.dataLength;
      }
    } else if (ext === 'flac') {
      // FLAC keeps a plain image in a PICTURE metadata block.
      const flac: FlacPicture | null = findFlacPicture(bytes);
      if (flac !== null) {
        start = flac.dataStart;
        length = flac.dataLength;
      }
    } else {
      const id3: Id3Picture | null = findId3Picture(bytes);
      if (id3 !== null) {
        start = id3.dataStart;
        length = id3.dataLength;
      }
    }
    if (length <= 0) {
      return null;
    }
    // A copy: createImageSource borrows the buffer, and the file buffer is reused.
    const data: Uint8Array = bytes.slice(start, start + length);
    const source: image.ImageSource = image.createImageSource(data.buffer as ArrayBuffer);
    const pixel: image.PixelMap = await source.createPixelMap({
      desiredSize: { width: 96, height: 96 }
    });
    await source.release();
    return pixel;
  } catch (e) {
    hilog.warn(0x0100, 'WatchMeta', 'embedded cover failed %{public}s', `${(e as Error).message}`);
    return null;
  } finally {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }
}

/** Reads the tags of one audio file. Errors are swallowed: a track without tags still plays. */
export async function readTrackMeta(realPath: string): Promise<TrackMeta> {
  const hit: TrackMeta | undefined = cache.get(realPath);
  if (hit !== undefined) {
    return hit;
  }
  const meta: TrackMeta = new TrackMeta();
  let extractor: media.AVMetadataExtractor | null = null;
  let file: fs.File | null = null;
  try {
    file = fs.openSync(realPath, fs.OpenMode.READ_ONLY);
    extractor = await media.createAVMetadataExtractor();
    extractor.fdSrc = { fd: file.fd, offset: 0, length: fs.statSync(realPath).size };
    const data: media.AVMetadata = await extractor.fetchMetadata();
    meta.title = data.title !== undefined ? data.title : '';
    meta.artist = data.artist !== undefined ? data.artist : '';
    meta.album = data.album !== undefined ? data.album : '';
    if (data.duration !== undefined) {
      const parsed: number = Number.parseInt(data.duration, 10);
      meta.durationMs = Number.isNaN(parsed) ? 0 : parsed;
    }
  } catch (e) {
    const err: BusinessError = e as BusinessError;
    hilog.warn(0x0100, 'WatchMeta', 'metadata failed: %{public}s', `${err.code} ${err.message}`);
  } finally {
    if (extractor !== null) {
      try {
        await extractor.release();
      } catch (e) {
      }
    }
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }

  // Sibling art wins (it is usually the album cover); the tag is the fallback.
  let cover: image.PixelMap | null = await siblingCover(realPath);
  if (cover === null) {
    cover = await embeddedCover(realPath);
  }
  meta.cover = cover;
  remember(realPath, meta);
  return meta;
}





