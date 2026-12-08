// Executable checks for file-type detection: the layer the list rows and the
// upload classifier both depend on. Metadata.ets has no imports, so it runs
// directly under Node type stripping.
//
//   node --experimental-transform-types tools/metadata.test.ts
import { MediaKind, Playability, extensionOf, mimeOf, kindOfName, kindFromMime, inspect }
  from '../out/logic/Metadata.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== extension ==');
check('lowercases', extensionOf('SONG.MP3') === 'mp3', extensionOf('SONG.MP3'));
check('last dot wins', extensionOf('a.b.c.txt') === 'txt', extensionOf('a.b.c.txt'));
check('no dot', extensionOf('README') === '', `"${extensionOf('README')}"`);
// A dotfile has no extension: the dot is the name's first character.
check('leading dot file has no extension', extensionOf('.bashrc') === '', "${extensionOf('.bashrc')}");
check('trailing dot', extensionOf('weird.') === '', `"${extensionOf('weird.')}"`);
check('chinese name with extension', extensionOf('画心-张靓颖.mp3') === 'mp3');

console.log('== kind from name ==');
check('jpg is an image', kindOfName('a.jpg') === MediaKind.IMAGE);
check('png is an image', kindOfName('a.png') === MediaKind.IMAGE);
check('mp3 is audio', kindOfName('a.mp3') === MediaKind.AUDIO);
check('flac is audio', kindOfName('a.flac') === MediaKind.AUDIO);
check('mp4 is video', kindOfName('a.mp4') === MediaKind.VIDEO);
check('mkv is video', kindOfName('a.mkv') === MediaKind.VIDEO);
check('txt is text', kindOfName('a.txt') === MediaKind.TEXT);
check('md is text', kindOfName('a.md') === MediaKind.TEXT);
check('zip is archive', kindOfName('a.zip') === MediaKind.ARCHIVE);
check('pdf is a document', kindOfName('a.pdf') === MediaKind.DOCUMENT,
  `got ${MediaKind[kindOfName('a.pdf')]}`);
check('unknown extension', kindOfName('a.qqq') === MediaKind.OTHER,
  `got ${MediaKind[kindOfName('a.qqq')]}`);
check('no extension', kindOfName('README') === MediaKind.OTHER);

console.log('== mime ==');
check('jpeg mime', mimeOf('a.jpg') === 'image/jpeg', mimeOf('a.jpg'));
check('mp3 mime', mimeOf('a.mp3') === 'audio/mpeg', mimeOf('a.mp3'));
check('unknown mime is octet-stream', mimeOf('a.qqq') === 'application/octet-stream', mimeOf('a.qqq'));

console.log('== kind from mime ==');
check('image/*', kindFromMime('image/png') === MediaKind.IMAGE);
check('audio/*', kindFromMime('audio/mpeg') === MediaKind.AUDIO);
check('video/*', kindFromMime('video/mp4') === MediaKind.VIDEO);
check('text/*', kindFromMime('text/plain') === MediaKind.TEXT);

console.log('== magic bytes beat the name ==');
{
  // PNG signature, but the file claims to be a .txt
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  const info = inspect('mislabelled.txt', 8, () => png);
  check('PNG signature wins over the extension', info.kind === MediaKind.IMAGE,
    `got ${MediaKind[info.kind]}`);
}
{
  // A real MP4 header: size + 'ftyp' + brand
  const mp4 = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D];
  const info = inspect('clip.bin', 12, () => mp4);
  check('ftyp makes it a video', info.kind === MediaKind.VIDEO, `got ${MediaKind[info.kind]}`);
  check('container is mp4', info.container === 'mp4', info.container);
}
{
  // Matroska / WebM signature
  const mkv = [0x1A, 0x45, 0xDF, 0xA3, 0x01, 0x00, 0x00, 0x00];
  const info = inspect('clip.dat', 8, () => mkv);
  check('EBML makes it an mkv', info.container === 'mkv', info.container);
}
{
  const empty = inspect('unknown.qqq', 0, () => []);
  check('empty head does not crash', empty.kind === MediaKind.OTHER, `got ${MediaKind[empty.kind]}`);
}

console.log('== playability is a policy, not a guess ==');
{
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  const image = inspect('a.png', 8, () => png);
  check('a PNG is playable on this device', image.policyPlayable === Playability.SYSTEM,
    `got ${Playability[image.policyPlayable]}`);
}
{
  const zip = [0x50, 0x4B, 0x03, 0x04];
  const archive = inspect('a.zip', 4, () => zip);
  // policyFor only answers for media kinds; a zip is not something the player
  // would ever be asked to open, so UNKNOWN is the intended answer.
  check('a zip has no playback policy', archive.policyPlayable === Playability.UNKNOWN,
    `got ${Playability[archive.policyPlayable]}`);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
// exitCode instead of exit(): process.exit() trips a libuv assert on Node 24/Win
process.exitCode = failures === 0 ? 0 : 1;



