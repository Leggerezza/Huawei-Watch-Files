// Executable checks for MP4/M4A cover art. The fixtures are real box layouts built
// byte by byte, including the full-box quirk that `meta` carries 4 bytes of
// version/flags before its children - the detail most hand-rolled parsers miss.
//
//   node --experimental-transform-types tools/mp4cover.test.ts
import { findMp4Picture } from '../out/logic/Mp4Cover.ts';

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

function size32(n: number): number[] {
  return [(n >> 24) & 0xFF, (n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF];
}

/** size + type + payload */
function box(type: string, payload: number[]): Uint8Array {
  const size = 8 + payload.length;
  return bytes(size32(size), ascii(type), payload);
}

const JPEG = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0xFF, 0xD9];
const PNG = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00];

/** data atom: 4-byte type flag, 4-byte locale, then the image */
function dataAtom(typeFlag: number, image: number[]): Uint8Array {
  return box('data', bytes(size32(typeFlag), [0, 0, 0, 0], image));
}

function m4a(cover: Uint8Array, extra: Uint8Array = new Uint8Array(0)): Uint8Array {
  const covr = box('covr', Array.from(cover));
  const ilst = box('ilst', bytes(Array.from(extra), Array.from(covr)));
  // meta is a full box: version/flags then children
  const meta = box('meta', bytes([0, 0, 0, 0], Array.from(ilst)));
  const udta = box('udta', Array.from(meta));
  const moov = box('moov', Array.from(udta));
  // a fake ftyp in front, as real files have
  const ftyp = box('ftyp', ascii('M4A '));
  return bytes(Array.from(ftyp), Array.from(moov));
}

console.log('== JPEG cover ==');
{
  const buf = m4a(dataAtom(13, JPEG));
  const pic = findMp4Picture(buf);
  check('found', pic !== null);
  if (pic !== null) {
    check('mime is jpeg', pic.mime === 'image/jpeg', pic.mime);
    check('length matches', pic.dataLength === JPEG.length, `${pic.dataLength}`);
    const slice = buf.slice(pic.dataStart, pic.dataStart + pic.dataLength);
    check('starts with SOI', slice[0] === 0xFF && slice[1] === 0xD8, `${slice[0]},${slice[1]}`);
    check('ends with EOI', slice[slice.length - 1] === 0xD9);
  }
}

console.log('== PNG cover ==');
{
  const pic = findMp4Picture(m4a(dataAtom(14, PNG)));
  check('found', pic !== null);
  if (pic !== null) {
    check('mime is png', pic.mime === 'image/png', pic.mime);
    check('length matches', pic.dataLength === PNG.length, `${pic.dataLength}`);
  }
}

console.log('== unknown flag ==');
{
  const pic = findMp4Picture(m4a(dataAtom(0, JPEG)));
  check('still returns the bytes', pic !== null && pic.dataLength === JPEG.length);
  check('mime is empty when the flag is unknown', pic !== null && pic.mime === '', pic === null ? 'null' : pic.mime);
}

console.log('== no cover ==');
{
  const ftyp = box('ftyp', ascii('M4A '));
  const moov = box('moov', Array.from(box('udta', Array.from(box('meta', bytes([0, 0, 0, 0], []))))));
  check('empty ilst means null', findMp4Picture(bytes(Array.from(ftyp), Array.from(moov))) === null);
  check('no moov means null', findMp4Picture(ftyp) === null);
  check('empty buffer', findMp4Picture(new Uint8Array(0)) === null);
}

console.log('== other ilst items before covr ==');
{
  // A title atom (©nam) precedes the cover, which is normal in real files.
  const nam = box('\u00A9nam', Array.from(dataAtom(1, ascii('song'))));
  const pic = findMp4Picture(m4a(dataAtom(13, JPEG), nam));
  check('skips unrelated items', pic !== null && pic.dataLength === JPEG.length,
    pic === null ? 'null' : `${pic.dataLength}`);
}

console.log('== truncated file ==');
{
  const full = m4a(dataAtom(13, JPEG));
  // Cut inside the covr payload: the head read stopped there.
  const cut = full.slice(0, full.length - 4);
  const pic = findMp4Picture(cut);
  check('truncated payload does not throw', pic === null || pic.dataLength > 0);
}

console.log('== a 64-bit sized box ==');
{
  // size==1 means the real size is a 64-bit value after the type.
  const payload = ascii('M4A ');
  const size = 8 + 8 + payload.length;
  const big = bytes([0, 0, 0, 1], ascii('ftyp'), size32(0), size32(size), payload);
  const pic = findMp4Picture(big);
  check('64-bit box header is skipped without crashing', pic === null);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
