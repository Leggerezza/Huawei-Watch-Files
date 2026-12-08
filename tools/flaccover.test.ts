// Executable checks for FLAC cover art. Fixtures are real metadata block layouts:
// "fLaC", a STREAMINFO block first (as every real file has), then a PICTURE block.
//
//   node --experimental-transform-types tools/flaccover.test.ts
import { findFlacPicture } from '../out/logic/FlacCover.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

function bytes(...parts: (number[] | Uint8Array)[]): Uint8Array {
  let total = 0;
  for (const p of parts) {
    total += p.length;
  }
  const out = new Uint8Array(total);
  let at = 0;
  for (const p of parts) {
    out.set(p as Uint8Array, at);
    at += p.length;
  }
  return out;
}

function ascii(s: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < s.length; i++) {
    out.push(s.charCodeAt(i));
  }
  return out;
}

function be32(n: number): number[] {
  return [(n >>> 24) & 0xFF, (n >>> 16) & 0xFF, (n >>> 8) & 0xFF, n & 0xFF];
}

function blockHeader(type: number, length: number, last: boolean): number[] {
  return [((last ? 0x80 : 0) | type) & 0xFF, (length >> 16) & 0xFF, (length >> 8) & 0xFF, length & 0xFF];
}

const JPEG = [0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03, 0xFF, 0xD9];

function pictureBlock(mime: string, description: string, image: number[], last: boolean): number[] {
  const payload = bytes(
    be32(3), // front cover
    be32(mime.length), ascii(mime),
    be32(description.length), ascii(description),
    be32(600), be32(600), be32(24), be32(0),
    be32(image.length), image
  );
  return Array.from(bytes(blockHeader(6, payload.length, last), payload));
}

function flacWith(pictureBlockBytes: number[]): Uint8Array {
  // STREAMINFO: 34 bytes, not the last block.
  const streamInfo = bytes(blockHeader(0, 34, false), new Uint8Array(34));
  return bytes(ascii('fLaC'), streamInfo, pictureBlockBytes);
}

console.log('== not a flac ==');
check('empty', findFlacPicture(new Uint8Array(0)) === null);
check('wrong magic', findFlacPicture(new Uint8Array([0x49, 0x44, 0x33, 0x03])) === null);
check('too short', findFlacPicture(new Uint8Array([0x66, 0x4C, 0x61])) === null);

console.log('== picture block ==');
{
  const buf = flacWith(pictureBlock('image/jpeg', 'cover', JPEG, true));
  const pic = findFlacPicture(buf);
  check('found', pic !== null);
  if (pic !== null) {
    check('mime', pic.mime === 'image/jpeg', pic.mime);
    check('length', pic.dataLength === JPEG.length, `${pic.dataLength}`);
    const slice = buf.slice(pic.dataStart, pic.dataStart + pic.dataLength);
    check('starts with SOI', slice[0] === 0xFF && slice[1] === 0xD8, `${slice[0]},${slice[1]}`);
    check('ends with EOI', slice[slice.length - 1] === 0xD9);
  }
}

console.log('== description and other blocks ==');
{
  // A long description must be skipped exactly, or the image offset is wrong.
  const buf = flacWith(pictureBlock('image/png', 'a long description here', [0x89, 0x50, 0x4E, 0x47], true));
  const pic = findFlacPicture(buf);
  check('found after a description', pic !== null);
  if (pic !== null) {
    check('mime is png', pic.mime === 'image/png', pic.mime);
    const slice = buf.slice(pic.dataStart, pic.dataStart + pic.dataLength);
    check('payload starts with the PNG signature', slice[0] === 0x89 && slice[1] === 0x50,
      `${slice[0]},${slice[1]}`);
  }
}
{
  // PICTURE in the middle, another block after it.
  const streamInfo = bytes(blockHeader(0, 34, false), new Uint8Array(34));
  const picture = bytes(pictureBlock('image/jpeg', '', JPEG, false));
  const padding = bytes(blockHeader(1, 8, true), new Uint8Array(8));
  const buf = bytes(ascii('fLaC'), streamInfo, picture, padding);
  const pic = findFlacPicture(buf);
  check('found when it is not the last block', pic !== null && pic.dataLength === JPEG.length);
}

console.log('== no picture ==');
{
  const streamInfo = bytes(blockHeader(0, 34, false), new Uint8Array(34));
  const padding = bytes(blockHeader(1, 8, true), new Uint8Array(8));
  check('streaminfo + padding only', findFlacPicture(bytes(ascii('fLaC'), streamInfo, padding)) === null);
}

console.log('== truncated ==');
{
  const full = flacWith(pictureBlock('image/jpeg', '', JPEG, true));
  const cut = full.slice(0, full.length - 3);
  const pic = findFlacPicture(cut);
  check('truncated block returns null rather than reading past', pic === null, pic === null ? '' : 'returned a picture');
}

console.log('== hostile lengths ==');
{
  // A block claiming 16 MB inside a small buffer must be rejected.
  const bogus = bytes(ascii('fLaC'), blockHeader(6, 0xFFFFFF, true));
  check('oversized block rejected', findFlacPicture(bogus) === null);
}
{
  // Picture block whose declared image length is larger than the block.
  const payload = bytes(
    be32(3), be32(0), be32(0), be32(1), be32(1), be32(8), be32(0), be32(9999), [1, 2, 3]
  );
  const block = bytes(blockHeader(6, payload.length, true), payload);
  check('image length beyond the block rejected', findFlacPicture(bytes(ascii('fLaC'), block)) === null);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
