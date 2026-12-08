// Executable checks for upload-name handling. These are the names that become
// files on the watch, so the hostile cases matter more than the ordinary ones.
//
//   node --experimental-transform-types tools/uploadname.test.ts
import { cleanUploadName, stageFileName } from '../out/logic/UploadName.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== ordinary names are accepted unchanged ==');
check('plain', cleanUploadName('song.mp3') === 'song.mp3');
check('chinese', cleanUploadName('画心-张靓颖.mp3') === '画心-张靓颖.mp3');
check('spaces inside', cleanUploadName('my file.txt') === 'my file.txt');
check('dots inside', cleanUploadName('a.b.c.txt') === 'a.b.c.txt');
check('leading and trailing spaces trimmed', cleanUploadName('  a.txt  ') === 'a.txt');
check('parentheses and brackets', cleanUploadName('track (1) [live].mp3') === 'track (1) [live].mp3');

console.log('== separators are refused, not rewritten ==');
check('forward slash', cleanUploadName('a/b.txt') === '', cleanUploadName('a/b.txt'));
check('backslash', cleanUploadName('a\\b.txt') === '');
check('traversal', cleanUploadName('../secret.txt') === '');
check('traversal with dots', cleanUploadName('..') === '');
check('current dir', cleanUploadName('.') === '');

console.log('== reserved characters ==');
for (const c of [':', '*', '?', '"', '<', '>', '|']) {
  check(`refuses ${c}`, cleanUploadName(`a${c}b.txt`) === '', cleanUploadName(`a${c}b.txt`));
}

console.log('== control characters ==');
check('NUL is refused', cleanUploadName('a\u0000b.txt') === '');
check('tab is refused', cleanUploadName('a\tb.txt') === '');
check('newline is refused', cleanUploadName('a\nb.txt') === '');
check('DEL is refused', cleanUploadName('a\u007Fb.txt') === '');

console.log('== empty-ish names ==');
check('empty', cleanUploadName('') === '');
check('only spaces', cleanUploadName('   ') === '');

console.log('== staging names substitute instead of refusing ==');
check('slash becomes underscore', stageFileName('a/b.txt') === 'a_b.txt', stageFileName('a/b.txt'));
check('colon becomes underscore', stageFileName('a:b.txt') === 'a_b.txt');
// The staging name must not start with a dot either (the staging file is itself
// dot-prefixed), so a traversal attempt is refused outright - even stricter than
// merely stripping the separator.
check('traversal is refused', stageFileName('../x') === '', stageFileName('../x'));
check('dot-prefixed backslash traversal is refused', stageFileName('..\\\\x') === '', stageFileName('..\\\\x'));
check('plain name kept', stageFileName('song.mp3') === 'song.mp3');
check('leading dot refused', stageFileName('.hidden') === '', stageFileName('.hidden'));
check('empty refused', stageFileName('') === '');
check('spaces trimmed', stageFileName('  a.txt  ') === 'a.txt');

console.log('== the staging prefix cannot be re-entered ==');
{
  // stageFileName prefixes with .upl-, so a name that already starts with a dot
  // would produce a file the final rename cannot reason about.
  check('dot-prefixed name is refused', stageFileName('...x') === '', stageFileName('...x'));
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;


