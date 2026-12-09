// Inserts a PICTURE metadata block (type 6) into a FLAC file, right after
// STREAMINFO, so the app's FLAC cover parser can be exercised on real hardware.
//
//   node tools/make-covered-flac.mjs <in.flac> <cover.jpg> <out.flac>
import { readFileSync, writeFileSync } from 'node:fs';

const [inPath, coverPath, outPath] = process.argv.slice(2);
if (!inPath || !coverPath || !outPath) {
  console.error('usage: make-covered-flac.mjs <in.flac> <cover.jpg> <out.flac>');
  process.exit(2);
}

const src = readFileSync(inPath);
if (src.subarray(0, 4).toString('latin1') !== 'fLaC') {
  console.error('not a flac file');
  process.exit(1);
}
const cover = readFileSync(coverPath);

// Walk the metadata blocks so the new one lands in the right place.
let at = 4;
let streamInfoEnd = 0;
for (;;) {
  const header = src[at];
  const last = (header & 0x80) !== 0;
  const type = header & 0x7f;
  const length = (src[at + 1] << 16) | (src[at + 2] << 8) | src[at + 3];
  const end = at + 4 + length;
  if (type === 0) {
    streamInfoEnd = end;
    break;
  }
  if (last) {
    console.error('no STREAMINFO block');
    process.exit(1);
  }
  at = end;
}

const mime = Buffer.from('image/jpeg', 'latin1');
const desc = Buffer.from('', 'latin1');
const body = Buffer.concat([
  Buffer.from([0, 0, 0, 3]),                       // picture type: front cover
  Buffer.from([(mime.length >> 24) & 0xff, (mime.length >> 16) & 0xff, (mime.length >> 8) & 0xff, mime.length & 0xff]),
  mime,
  Buffer.from([(desc.length >> 24) & 0xff, (desc.length >> 16) & 0xff, (desc.length >> 8) & 0xff, desc.length & 0xff]),
  desc,
  Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), // width/height/depth/colors: 0
  Buffer.from([
    (cover.length >>> 24) & 0xff, (cover.length >>> 16) & 0xff, (cover.length >>> 8) & 0xff, cover.length & 0xff
  ]),
  cover
]);

const header = Buffer.from([
  0x80 | 0x06, // last-block flag will be fixed below; type 6 = PICTURE
  (body.length >> 16) & 0xff,
  (body.length >> 8) & 0xff,
  body.length & 0xff
]);

// Everything after STREAMINFO keeps its own last-block flags, so mark ours as
// "not last" unless STREAMINFO was the only block.
const streamInfoHeader = src[4];
const wasLast = (streamInfoHeader & 0x80) !== 0;
header[0] = wasLast ? (0x80 | 0x06) : 0x06;

const head = src.subarray(0, 4);
const streamInfo = src.subarray(4, streamInfoEnd);
const rest = src.subarray(streamInfoEnd);

// If our block is last, STREAMINFO must stop claiming it is.
const newStreamInfo = Buffer.from(streamInfo);
if (wasLast) {
  newStreamInfo[0] = newStreamInfo[0] & 0x7f;
}

writeFileSync(outPath, Buffer.concat([head, newStreamInfo, header, body, rest]));
console.log(`wrote ${outPath}: picture body ${body.length} bytes (cover ${cover.length})`);
