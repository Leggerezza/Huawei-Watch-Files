// Adds an iTunes-style cover to an .m4a/.mp4: moov > udta > meta > ilst > covr.
//
// The atom tree is rebuilt bottom-up with 32-bit sizes; an existing udta is kept
// (its other children survive) and an existing ilst is merged rather than
// replaced, so real metadata is not destroyed.
//
//   node tools/make-covered-m4a.mjs <in.m4a> <cover.jpg> <out.m4a>
import { readFileSync, writeFileSync } from 'node:fs';

const [inPath, coverPath, outPath] = process.argv.slice(2);
if (!inPath || !coverPath || !outPath) {
  console.error('usage: make-covered-m4a.mjs <in.m4a> <cover.jpg> <out.m4a>');
  process.exit(2);
}

function atoms(buf, start, end) {
  const list = [];
  let at = start;
  while (at + 8 <= end) {
    const size = buf.readUInt32BE(at);
    const type = buf.toString('latin1', at + 4, at + 8);
    if (size < 8 || at + size > end) {
      break;
    }
    list.push({ type, start: at, size, bodyStart: at + 8, bodyEnd: at + size });
    at += size;
  }
  return list;
}

function box(type, ...parts) {
  const body = Buffer.concat(parts);
  const head = Buffer.alloc(8);
  head.writeUInt32BE(body.length + 8, 0);
  head.write(type, 4, 'latin1');
  return Buffer.concat([head, body]);
}

const src = readFileSync(inPath);
const top = atoms(src, 0, src.length);
const moov = top.find((a) => a.type === 'moov');
if (!moov) {
  console.error('no moov atom');
  process.exit(1);
}
const moovChildren = atoms(src, moov.bodyStart, moov.bodyEnd);
const cover = readFileSync(coverPath);

// data atom: type 13 = JPEG, locale 0.
const dataHead = Buffer.alloc(8);
dataHead.writeUInt32BE(13, 0);
dataHead.writeUInt32BE(0, 4);
const dataAtom = box('data', dataHead, cover);
const covrAtom = box('covr', dataAtom);

function buildIlst(existing) {
  if (!existing) {
    return box('ilst', covrAtom);
  }
  const kids = atoms(src, existing.bodyStart, existing.bodyEnd).filter((k) => k.type !== 'covr');
  const kept = kids.map((k) => src.subarray(k.start, k.start + k.size));
  return box('ilst', ...kept, covrAtom);
}

const oldUdta = moovChildren.find((a) => a.type === 'udta');
let newUdta;
if (oldUdta) {
  const udtaKids = atoms(src, oldUdta.bodyStart, oldUdta.bodyEnd);
  const oldMeta = udtaKids.find((a) => a.type === 'meta');
  if (oldMeta) {
    // meta is a full box: 4 bytes of version/flags, then children.
    const metaKids = atoms(src, oldMeta.bodyStart + 4, oldMeta.bodyEnd);
    const oldIlst = metaKids.find((a) => a.type === 'ilst');
    const rebuilt = [];
    for (const k of metaKids) {
      if (k.type === 'ilst') {
        rebuilt.push(buildIlst(oldIlst));
      } else {
        rebuilt.push(src.subarray(k.start, k.start + k.size));
      }
    }
    if (!oldIlst) {
      rebuilt.push(buildIlst(null));
    }
    const meta = box('meta', src.subarray(oldMeta.bodyStart, oldMeta.bodyStart + 4), ...rebuilt);
    const others = udtaKids
      .filter((k) => k.type !== 'meta')
      .map((k) => src.subarray(k.start, k.start + k.size));
    newUdta = box('udta', ...others, meta);
  } else {
    newUdta = box('udta', src.subarray(oldUdta.bodyStart, oldUdta.bodyEnd), buildMeta());
  }
} else {
  newUdta = box('udta', buildMeta());
}

function buildMeta() {
  // hdlr inside meta: version/flags, predefined, handler 'mdir', manufacturer
  // 'appl', no name.
  const hdlrBody = Buffer.alloc(24);
  hdlrBody.write('mdir', 8, 'latin1');
  hdlrBody.write('appl', 12, 'latin1');
  const hdlr = box('hdlr', hdlrBody);
  return box('meta', Buffer.alloc(4), hdlr, buildIlst(null));
}

const moovParts = [];
for (const k of moovChildren) {
  if (k.type === 'udta') {
    moovParts.push(newUdta);
  } else {
    moovParts.push(src.subarray(k.start, k.start + k.size));
  }
}
if (!oldUdta) {
  moovParts.push(newUdta);
}

const out = [];
for (const a of top) {
  if (a.type === 'moov') {
    out.push(box('moov', ...moovParts));
  } else {
    out.push(src.subarray(a.start, a.start + a.size));
  }
}
writeFileSync(outPath, Buffer.concat(out));
console.log(`wrote ${outPath}: cover ${cover.length} bytes, udta ${newUdta.length} bytes`);
