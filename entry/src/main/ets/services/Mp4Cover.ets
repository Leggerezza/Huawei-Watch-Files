/**
 * Embedded cover art in an MP4/M4A container.
 *
 * .m4a files are common in music libraries and they carry art differently from an
 * mp3: a `covr` item inside `moov/udta/meta/ilst`, holding one or more `data`
 * atoms whose first four payload bytes are a type flag (13 = JPEG, 14 = PNG).
 *
 * The parser walks only the boxes it needs and only within the head buffer the
 * caller read, so a 3 GB video cannot make it scan the whole file. Pure byte work,
 * no platform imports.
 */

export class Mp4Picture {
  /** image/jpeg, image/png, or '' when the flag is unknown. */
  mime: string = '';
  dataStart: number = 0;
  dataLength: number = 0;
}

/** Box header at `at`: returns its size and payload start, or 0 size when invalid. */
class Box {
  size: number = 0;
  type: string = '';
  body: number = 0;
}

function readBox(bytes: Uint8Array, at: number, limit: number): Box | null {
  if (at + 8 > limit) {
    return null;
  }
  let size: number = (bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3];
  const type: string = String.fromCharCode(bytes[at + 4], bytes[at + 5], bytes[at + 6], bytes[at + 7]);
  let body: number = at + 8;
  if (size === 1) {
    // 64-bit size follows the type; we only need the low 32 bits, and a box that
    // large is outside the read window anyway.
    if (at + 16 > limit) {
      return null;
    }
    size = (bytes[at + 12] << 24) | (bytes[at + 13] << 16) | (bytes[at + 14] << 8) | bytes[at + 15];
    body = at + 16;
  } else if (size === 0) {
    size = limit - at; // extends to the end
  }
  if (size < 8 || at + size > limit) {
    // Truncated tail: the caller only read the head of the file, which is normal.
    if (size <= 0) {
      return null;
    }
    size = limit - at;
  }
  const box: Box = new Box();
  box.size = size;
  box.type = type;
  box.body = body;
  return box;
}

/** Child boxes of a container body, visiting each once. */
function findChild(bytes: Uint8Array, start: number, limit: number, type: string): Box | null {
  let at: number = start;
  let guard: number = 0;
  while (at + 8 <= limit && guard < 512) {
    const box: Box | null = readBox(bytes, at, limit);
    if (box === null) {
      return null;
    }
    if (box.type === type) {
      return box;
    }
    if (box.size <= 0) {
      return null;
    }
    at += box.size;
    guard += 1;
  }
  return null;
}

/**
 * Finds the first embedded cover in an MP4/M4A head buffer.
 *
 * @param bytes the beginning of the file (a few MB is plenty)
 */
export function findMp4Picture(bytes: Uint8Array): Mp4Picture | null {
  const limit: number = bytes.length;
  const moov: Box | null = findChild(bytes, 0, limit, 'moov');
  if (moov === null) {
    return null;
  }
  const udta: Box | null = findChild(bytes, moov.body, limit, 'udta');
  if (udta === null) {
    return null;
  }
  const meta: Box | null = findChild(bytes, udta.body, limit, 'meta');
  if (meta === null) {
    return null;
  }
  // `meta` is a full box: 4 bytes of version/flags before its children.
  const ilst: Box | null = findChild(bytes, meta.body + 4, limit, 'ilst');
  if (ilst === null) {
    return null;
  }
  const covr: Box | null = findChild(bytes, ilst.body, limit, 'covr');
  if (covr === null) {
    return null;
  }
  const data: Box | null = findChild(bytes, covr.body, limit, 'data');
  if (data === null) {
    return null;
  }
  // `data` is: version(1) flags(3) -> the 4-byte type lives in the flags field.
  if (data.body + 8 > limit) {
    return null;
  }
  const typeFlag: number = ((bytes[data.body] & 0xFF) << 24) | ((bytes[data.body + 1] & 0xFF) << 16) |
    ((bytes[data.body + 2] & 0xFF) << 8) | (bytes[data.body + 3] & 0xFF);
  const start: number = data.body + 8; // 4 flag bytes + 4 locale bytes
  const length: number = data.body + (data.size - 8) - start;
  if (length <= 0) {
    return null;
  }
  const picture: Mp4Picture = new Mp4Picture();
  // 13 = JPEG, 14 = PNG, 27 = BMP in the iTunes convention.
  picture.mime = typeFlag === 13 ? 'image/jpeg' : (typeFlag === 14 ? 'image/png' : '');
  picture.dataStart = start;
  picture.dataLength = length;
  return picture;
}
