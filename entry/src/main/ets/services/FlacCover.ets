/**
 * Embedded cover art in a FLAC file.
 *
 * FLAC starts with "fLaC" followed by metadata blocks. Block type 6 is a PICTURE
 * block that already contains a plain image payload, which makes it the easy case
 * (the other common route is a base64 METADATA_BLOCK_PICTURE inside the Vorbis
 * comment, block type 4).
 *
 * Pure byte work, no platform imports.
 */

export class FlacPicture {
  mime: string = '';
  dataStart: number = 0;
  dataLength: number = 0;
}

/** Reads a big-endian 32-bit integer, or -1 when it runs past the buffer. */
function u32(bytes: Uint8Array, at: number, limit: number): number {
  if (at + 4 > limit) {
    return -1;
  }
  return ((bytes[at] & 0xFF) << 24) | ((bytes[at + 1] & 0xFF) << 16) |
    ((bytes[at + 2] & 0xFF) << 8) | (bytes[at + 3] & 0xFF);
}

/**
 * Finds the first PICTURE block in a FLAC head buffer.
 *
 * @param bytes the beginning of the file
 */
export function findFlacPicture(bytes: Uint8Array): FlacPicture | null {
  const limit: number = bytes.length;
  // "fLaC"
  if (limit < 8 || bytes[0] !== 0x66 || bytes[1] !== 0x4C || bytes[2] !== 0x61 || bytes[3] !== 0x43) {
    return null;
  }
  let at: number = 4;
  let last: boolean = false;
  let guard: number = 0;
  while (!last && at + 4 <= limit && guard < 128) {
    const header: number = bytes[at];
    last = (header & 0x80) !== 0;
    const type: number = header & 0x7F;
    const length: number = (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3];
    const body: number = at + 4;
    const bodyEnd: number = body + length;
    if (bodyEnd > limit) {
      // The caller read only the head of the file; the block is out of range.
      return null;
    }
    if (type === 6) {
      return parsePictureBlock(bytes, body, bodyEnd);
    }
    at = bodyEnd;
    guard += 1;
  }
  return null;
}

/** PICTURE block body: type, mime, description, dimensions, then the image. */
function parsePictureBlock(bytes: Uint8Array, body: number, end: number): FlacPicture | null {
  let at: number = body;
  // picture type (4)
  if (at + 4 > end) {
    return null;
  }
  at += 4;
  const mimeLength: number = u32(bytes, at, end);
  if (mimeLength < 0 || at + 4 + mimeLength > end) {
    return null;
  }
  at += 4;
  let mime: string = '';
  for (let i = 0; i < mimeLength; i++) {
    mime += String.fromCharCode(bytes[at + i]);
  }
  at += mimeLength;
  const descLength: number = u32(bytes, at, end);
  if (descLength < 0 || at + 4 + descLength > end) {
    return null;
  }
  at += 4 + descLength;
  // width, height, depth, colors: four 32-bit values
  if (at + 16 > end) {
    return null;
  }
  at += 16;
  const dataLength: number = u32(bytes, at, end);
  if (dataLength <= 0 || at + 4 + dataLength > end) {
    return null;
  }
  at += 4;
  const picture: FlacPicture = new FlacPicture();
  picture.mime = mime;
  picture.dataStart = at;
  picture.dataLength = dataLength;
  return picture;
}
