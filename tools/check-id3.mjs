// Does the ID3 parser find the APIC frame in a file we built ourselves?
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { findId3Picture } from '../out/logic/Id3Cover.ts';

const file = process.argv[2];
const cover = process.argv[3];
const bytes = new Uint8Array(readFileSync(file));
const found = findId3Picture(bytes);
const expected = readFileSync(cover);

if (found === null) {
  console.log('RESULT: no picture found');
  process.exit(1);
}
const slice = bytes.subarray(found.dataStart, found.dataStart + found.dataLength);
console.log('version:', found.version, 'mime:', JSON.stringify(found.mime), 'data:', slice.length, 'bytes');
const a = createHash('sha256').update(Buffer.from(slice)).digest('hex');
const b = createHash('sha256').update(expected).digest('hex');
console.log(a === b ? 'RESULT: identical to the source jpeg' : 'RESULT: bytes differ');
process.exitCode = a === b ? 0 : 1;

