/**
 * Embedded cover art from an MP3, read straight out of the ID3v2 tag.
 *
 * The platform's AVMetadataExtractor on this image exposes title/artist/album but
 * no picture (AVMetadata has no albumArt field and there is no fetchAlbumArt), so
 * an MP3 whose art lives in its tag would show the letter tile. ID3v2 carries the
 * art in an APIC frame (PIC in v2.2), and finding it is a few dozen bytes of byte
 * matching - no dependency, fully testable.
 *
 * This returns the *location* of the image inside the tag; decoding it is the
 * caller's job (image.createImageSource on a buffer slice).
 */

export class Id3Picture {
  /** MIME type as stored, e.g. image/jpeg; empty when the frame does not say. */
  mime: string = '';
  /** Offset of the first image byte within the buffer passed to the parser. */
  dataStart: number = 0;
  dataLength: number = 0;
  /** ID3 version the frame came from: 2, 3 or 4. */
  version: number = 0;
}

/** ID3v2 sizes are syncsafe: 7 bits per byte, high bits always clear. */
function syncSafe(bytes: Uint8Array, at: number): number {
  return ((bytes[at] & 0x7F) << 21) | ((bytes[at + 1] & 0x7F) << 14) |
    ((bytes[at + 2] & 0x7F) << 7) | (bytes[at + 3] & 0x7F);
}

function plainSize(bytes: Uint8Array, at: number): number {
  return (bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3];
}

/** Latin-1 string from `start` up to a NUL or `limit`. */
function latin1z(bytes: Uint8Array, start: number, limit: number): string {
  let out: string = '';
  for (let i = start; i < limit; i++) {
    const b: number = bytes[i];
    if (b === 0) {
      break;
    }
    out += String.fromCharCode(b);
  }
  return out;
}

/** Skips a NUL-terminated string whose encoding depends on the frame's encoding byte. */
function skipString(bytes: Uint8Array, start: number, limit: number, encoding: number): number {
  if (encoding === 1 || encoding === 2) {
    // UTF-16: two-byte aligned NUL
    for (let i = start; i + 1 < limit; i += 2) {
      if (bytes[i] === 0 && bytes[i + 1] === 0) {
        return i + 2;
      }
    }
    return limit;
  }
  for (let i = start; i < limit; i++) {
    if (bytes[i] === 0) {
      return i + 1;
    }
  }
  return limit;
}

/**
 * Finds the first attached picture in an ID3v2 tag.
 *
 * @param bytes the beginning of an MP3 file (a few hundred KB is plenty)
 * @returns the picture location, or null when there is no tag or no picture
 */
export function findId3Picture(bytes: Uint8Array): Id3Picture | null {
  if (bytes.length < 10 || bytes[0] !== 0x49 || bytes[1] !== 0x44 || bytes[2] !== 0x33) {
    return null; // not "ID3"
  }
  const version: number = bytes[3];
  if (version < 2 || version > 4) {
    return null;
  }
  const tagSize: number = syncSafe(bytes, 6);
  const tagEnd: number = Math.min(bytes.length, 10 + tagSize);
  let at: number = 10;
  // v2.2 uses 3-byte frame ids and 3-byte sizes; v2.3/v2.4 use 4 and 4.
  const idLength: number = version === 2 ? 3 : 4;
  const headerLength: number = version === 2 ? 6 : 10;
  while (at + headerLength <= tagEnd) {
    const id: string = latin1z(bytes, at, at + idLength);
    if (id.length !== idLength) {
      break;
    }
    let size: number = 0;
    if (version === 2) {
      size = (bytes[at + 3] << 16) | (bytes[at + 4] << 8) | bytes[at + 5];
    } else if (version === 3) {
      size = plainSize(bytes, at + 4);
    } else {
      size = syncSafe(bytes, at + 4);
    }
    if (size <= 0 || at + headerLength + size > tagEnd) {
      break;
    }
    const body: number = at + headerLength;
    const bodyEnd: number = body + size;
    const wanted: string = version === 2 ? 'PIC' : 'APIC';
    if (id === wanted) {
      const encoding: number = bytes[body];
      let mime: string = '';
      let cursor: number = body + 1;
      if (version === 2) {
        // v2.2 stores a 3-character image format instead of a MIME type.
        const format: string = latin1z(bytes, cursor, cursor + 3);
        mime = format === 'JPG' ? 'image/jpeg' : (format === 'PNG' ? 'image/png' : '');
        cursor += 3;
      } else {
        mime = latin1z(bytes, cursor, bodyEnd);
        cursor += mime.length + 1;
      }
      // picture type byte
      if (cursor >= bodyEnd) {
        return null;
      }
      cursor += 1;
      // description, terminated according to the frame's encoding
      cursor = skipString(bytes, cursor, bodyEnd, encoding);
      if (cursor >= bodyEnd) {
        return null;
      }
      const picture: Id3Picture = new Id3Picture();
      picture.mime = mime.length > 0 ? mime : 'image/jpeg';
      picture.dataStart = cursor;
      picture.dataLength = bodyEnd - cursor;
      picture.version = version;
      return picture;
    }
    at = bodyEnd;
  }
  return null;
}
