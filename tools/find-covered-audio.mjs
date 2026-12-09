// Finds audio files in a folder tree that carry their own artwork, using the
// app's own parsers - the same code the watch runs.
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { findId3Picture } from '../out/logic/Id3Cover.ts';
import { findMp4Picture } from '../out/logic/Mp4Cover.ts';
import { findFlacPicture } from '../out/logic/FlacCover.ts';

const root = process.argv[2];
const exts = new Set(['mp3', 'm4a', 'm4b', 'mp4', 'flac']);
const found = [];

function walk(dir, depth) {
  if (depth > 4) {
    return;
  }
  let entries;
  try {
    entries = readdirSync(dir);
  } catch {
    return;
  }
  for (const name of entries) {
    const full = join(dir, name);
    let st;
    try {
      st = statSync(full);
    } catch {
      continue;
    }
    if (st.isDirectory()) {
      walk(full, depth + 1);
      continue;
    }
    const dot = name.lastIndexOf('.');
    if (dot < 0 || !exts.has(name.substring(dot + 1).toLowerCase())) {
      continue;
    }
    if (st.size > 60 * 1024 * 1024) {
      continue;
    }
    const ext = name.substring(dot + 1).toLowerCase();
    const head = new Uint8Array(readFileSync(full).subarray(0, 2 * 1024 * 1024));
    let picture = null;
    if (ext === 'm4a' || ext === 'm4b' || ext === 'mp4') {
      picture = findMp4Picture(head);
    } else if (ext === 'flac') {
      picture = findFlacPicture(head);
    } else {
      picture = findId3Picture(head);
    }
    if (picture !== null) {
      found.push({ full, ext, len: picture.dataLength, mime: picture.mime });
    }
  }
}

walk(root, 0);
for (const f of found) {
  console.log(`${f.ext}\t${f.len}\t${f.mime}\t${f.full}`);
}
console.log(`\n${found.length} file(s) with embedded art`);
