// Executable checks for the ID3v2 cover-art reader. Fixtures are real tag bytes
// built here, so the parser runs against what an MP3 actually contains rather than
// against a convenient shape.
//
//   node --experimental-transform-types tools/id3cover.test.ts
import { findId3Picture } from '../out/logic/Id3Cover.ts';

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

function syncSafeBytes(n: number): number[] {
  return [(n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F];
}

function plainBytes(n: number): number[] {
  return [(n >> 24) & 0xFF, (n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF];
}

// A fake JPEG payload: the parser must return exactly these bytes' location.
const IMAGE = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0xFF, 0xD9];

/** ID3v2.3 tag with one APIC frame (size is a plain big-endian integer). */
function tagV23(mime: string, description: string, encoding: number): Uint8Array {
  const desc = encoding === 1
    ? bytes(ascii(description), [0, 0])
    : bytes(ascii(description), [0]);
  const body = bytes([encoding], ascii(mime), [0], [0x03], desc, IMAGE);
  const frameHeader = bytes(ascii('APIC'), plainBytes(body.length), [0, 0]);
  const frame = bytes(frameHeader, body);
  const header = bytes(ascii('ID3'), [3, 0], [0], syncSafeBytes(frame.length));
  return bytes(header, frame, [0, 0]);
}

/** ID3v2.4 tag: frame sizes are syncsafe. */
function tagV24(): Uint8Array {
  const body = bytes([0], ascii('image/png'), [0], [0x03], [0], [0x89, 0x50, 0x4E, 0x47]);
  const frame = bytes(ascii('APIC'), syncSafeBytes(body.length), [0, 0], body);
  const header = bytes(ascii('ID3'), [4, 0], [0], syncSafeBytes(frame.length));
  return bytes(header, frame, [0, 0]);
}

/** ID3v2.2 tag: 3-byte ids and sizes, PIC frame with a 3-character format. */
function tagV22(): Uint8Array {
  const body = bytes([0], ascii('JPG'), [0x03], [0], IMAGE);
  const frame = bytes(ascii('PIC'), [(body.length >> 16) & 0xFF, (body.length >> 8) & 0xFF, body.length & 0xFF], body);
  const header = bytes(ascii('ID3'), [2, 0], [0], syncSafeBytes(frame.length));
  return bytes(header, frame, [0, 0]);
}

console.log('== not an ID3 file ==');
check('empty', findId3Picture(new Uint8Array(0)) === null);
check('short', findId3Picture(new Uint8Array([0x49, 0x44])) === null);
check('plain mp3 frame', findId3Picture(new Uint8Array([0xFF, 0xFB, 0x90, 0x64])) === null);

console.log('== v2.3 APIC ==');
{
  const buf = tagV23('image/jpeg', 'cover', 0);
  const pic = findId3Picture(buf);
  check('found', pic !== null);
  if (pic !== null) {
    check('mime', pic.mime === 'image/jpeg', pic.mime);
    check('version', pic.version === 3, `${pic.version}`);
    check('length matches the payload', pic.dataLength === IMAGE.length, `${pic.dataLength}`);
    const slice = buf.slice(pic.dataStart, pic.dataStart + pic.dataLength);
    check('payload is the JPEG', slice[0] === 0xFF && slice[1] === 0xD8, `${slice[0]},${slice[1]}`);
    check('payload ends correctly', slice[slice.length - 1] === 0xD9, `${slice[slice.length - 1]}`);
  }
}

console.log('== UTF-16 description ==');
{
  const pic = findId3Picture(tagV23('image/png', 'ab', 1));
  check('found with UTF-16 description', pic !== null);
  if (pic !== null) {
    check('mime still right', pic.mime === 'image/png', pic.mime);
    check('payload still right', pic.dataLength === IMAGE.length, `${pic.dataLength}`);
  }
}

console.log('== v2.4 syncsafe frame size ==');
{
  const pic = findId3Picture(tagV24());
  check('found', pic !== null);
  if (pic !== null) {
    check('version 4', pic.version === 4, `${pic.version}`);
    check('png mime', pic.mime === 'image/png', pic.mime);
    check('four byte payload', pic.dataLength === 4, `${pic.dataLength}`);
  }
}

console.log('== v2.2 PIC ==');
{
  const pic = findId3Picture(tagV22());
  check('found', pic !== null);
  if (pic !== null) {
    check('version 2', pic.version === 2, `${pic.version}`);
    check('JPG mapped to image/jpeg', pic.mime === 'image/jpeg', pic.mime);
    check('payload length', pic.dataLength === IMAGE.length, `${pic.dataLength}`);
  }
}

console.log('== tag without a picture ==');
{
  const title = bytes(ascii('TIT2'), plainBytes(4), [0, 0], [0], ascii('abc'));
  const header = bytes(ascii('ID3'), [3, 0], [0], syncSafeBytes(title.length));
  check('no APIC means null', findId3Picture(bytes(header, title)) === null);
}

console.log('== robustness ==');
{
  // Truncated tag: declared size is larger than the buffer.
  const buf = tagV23('image/jpeg', 'x', 0);
  const cut = buf.slice(0, Math.floor(buf.length / 2));
  const pic = findId3Picture(cut);
  check('truncated tag does not throw', pic === null || pic.dataLength > 0);
}
{
  // A bogus huge frame size must not read past the end.
  const bogus = bytes(ascii('ID3'), [3, 0], [0], syncSafeBytes(100), ascii('APIC'), plainBytes(0x7FFFFFFF), [0, 0]);
  check('huge frame size is rejected', findId3Picture(bogus) === null);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
