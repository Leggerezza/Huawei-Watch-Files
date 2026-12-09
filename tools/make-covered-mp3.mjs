// Prepends an ID3v2.3 tag with an APIC frame to an existing mp3, so the watch has
// a real file whose cover lives inside the tag rather than next to it.
//
//   node tools/make-covered-mp3.mjs <in.mp3> <cover.jpg> <out.mp3>
import { readFileSync, writeFileSync } from 'node:fs';

const [inPath, coverPath, outPath] = process.argv.slice(2);
if (!inPath || !coverPath || !outPath) {
  console.error('usage: make-covered-mp3.mjs <in.mp3> <cover.jpg> <out.mp3>');
  process.exit(2);
}

const audio = readFileSync(inPath);
const cover = readFileSync(coverPath);

const mime = Buffer.from('image/jpeg\0', 'latin1');
const description = Buffer.from([0x00]); // ISO-8859-1, empty
const body = Buffer.concat([
  Buffer.from([0x00]),      // text encoding: ISO-8859-1
  mime,
  Buffer.from([0x03]),      // picture type: front cover
  description,
  cover
]);

const frameHeader = Buffer.alloc(10);
frameHeader.write('APIC', 0, 'latin1');
frameHeader.writeUInt32BE(body.length, 4); // v2.3 frame size is a plain integer
frameHeader.writeUInt16BE(0, 8);           // flags

const frame = Buffer.concat([frameHeader, body]);

function syncSafe(n) {
  return Buffer.from([(n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f]);
}

const header = Buffer.concat([
  Buffer.from('ID3', 'latin1'),
  Buffer.from([0x03, 0x00]), // v2.3.0
  Buffer.from([0x00]),       // flags
  syncSafe(frame.length)
]);

writeFileSync(outPath, Buffer.concat([header, frame, audio]));
console.log(`wrote ${outPath}: tag ${header.length + frame.length} bytes, cover ${cover.length} bytes, audio ${audio.length} bytes`);
