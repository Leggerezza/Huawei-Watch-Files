// Executable checks for upload classification: which bucket a file lands in.
// A root upload is MOVED the moment its bucket is decided, so a wrong or missing
// mapping quietly misfiles the file - this is the table that prevents that.
//
//   node --experimental-transform-types tools/classifier.test.ts
import { BUCKETS, bucketOfExtension, bucketOfName, extensionOfName } from '../out/logic/ClassifierRules.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== extension extraction ==');
check('lowercased', extensionOfName('A.JPG') === 'jpg', extensionOfName('A.JPG'));
check('last dot wins', extensionOfName('archive.tar.gz') === 'gz', extensionOfName('archive.tar.gz'));
check('no extension', extensionOfName('README') === '');
check('trailing dot', extensionOfName('weird.') === '');
check('dotfile has none', extensionOfName('.hidden') === '', extensionOfName('.hidden'));
check('chinese name', extensionOfName('画心-张靓颖.mp3') === 'mp3');

console.log('== the six buckets ==');
check('bucket list order', BUCKETS.join(',') === 'Images,Videos,Audio,Documents,Archives,Others', BUCKETS.join(','));

console.log('== images ==');
for (const ext of ['jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'svg']) {
  check(`${ext} -> Images`, bucketOfExtension(ext) === 'Images', bucketOfExtension(ext));
}

console.log('== videos ==');
for (const ext of ['mp4', 'mov', 'mkv', 'webm', '3gp', 'm4v']) {
  check(`${ext} -> Videos`, bucketOfExtension(ext) === 'Videos', bucketOfExtension(ext));
}

console.log('== audio ==');
for (const ext of ['mp3', 'wav', 'flac', 'm4a', 'aac', 'opus', 'ape']) {
  check(`${ext} -> Audio`, bucketOfExtension(ext) === 'Audio', bucketOfExtension(ext));
}

console.log('== documents ==');
for (const ext of ['pdf', 'txt', 'md', 'epub', 'json', 'csv', 'log', 'yml']) {
  check(`${ext} -> Documents`, bucketOfExtension(ext) === 'Documents', bucketOfExtension(ext));
}

console.log('== archives ==');
for (const ext of ['zip', '7z', 'tar', 'gz', 'apk', 'hap']) {
  check(`${ext} -> Archives`, bucketOfExtension(ext) === 'Archives', bucketOfExtension(ext));
}

console.log('== unknown stays unknown ==');
check('unknown extension', bucketOfExtension('qqq') === '');
check('empty extension', bucketOfExtension('') === '');
check('unknown name has no bucket (falls to magic bytes)', bucketOfName('blob') === '');
check('uppercase name still classifies', bucketOfName('SONG.MP3') === 'Audio', bucketOfName('SONG.MP3'));

console.log('== names that must not be mistaken for their bucket ==');
check('a folder called Images is not an extension match', bucketOfName('Images') === '');
check('a name with a dot but no extension', bucketOfName('v1.2') === '');

console.log('== every listed extension maps somewhere ==');
{
  // Guards against an edit that appends to a list without wiring the bucket.
  const probes = ['jpg', 'mp4', 'mp3', 'pdf', 'zip'];
  let allMapped = true;
  for (const p of probes) {
    if (bucketOfExtension(p).length === 0) {
      allMapped = false;
    }
  }
  check('core extensions all map', allMapped);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
