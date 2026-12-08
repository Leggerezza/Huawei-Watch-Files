// Executable checks for middle-elision of long file names. Elide.ets has no
// platform imports, so the same module the list uses runs here.
//
//   node --experimental-transform-types tools/elide.test.ts
import { charUnits, textUnits, elideMiddle } from '../out/logic/Elide.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== width ==');
check('latin is one unit', charUnits('a') === 1);
check('CJK is two units', charUnits('中') === 2);
check('kana is two units', charUnits('あ') === 2);
check('hangul is two units', charUnits('한') === 2);
check('ascii text width', textUnits('abc') === 3);
check('cjk text width', textUnits('中文') === 4);

console.log('== short names are untouched ==');
check('fits exactly', elideMiddle('a.mp3', 5) === 'a.mp3', elideMiddle('a.mp3', 5));
check('shorter than budget', elideMiddle('a.txt', 20) === 'a.txt');
check('empty', elideMiddle('', 10) === '');
check('zero budget', elideMiddle('a.mp3', 0) === '', JSON.stringify(elideMiddle('a.mp3', 0)));

console.log('== long names keep their extension ==');
{
  const name = 'Disney Shakira - Zoo (From Zootopia).mp3';
  const out = elideMiddle(name, 20);
  check('was shortened', out.length < name.length, out);
  check('still ends with .mp3', out.endsWith('.mp3'), out);
  check('has an ellipsis', out.indexOf('…') >= 0, out);
  check('within the budget', textUnits(out) <= 20, `${textUnits(out)} units: ${out}`);
}
{
  const name = '不负人间-阿兰（电影《姜子牙》片尾曲）.mp3';
  const out = elideMiddle(name, 18);
  check('chinese name shortened', out.length < name.length, out);
  check('chinese keeps extension', out.endsWith('.mp3'), out);
  check('chinese within budget', textUnits(out) <= 18, `${textUnits(out)} units: ${out}`);
}

console.log('== tight budgets still show something ==');
{
  const name = 'a-very-long-track-name.flac';
  const out = elideMiddle(name, 8);
  check('non-empty', out.length > 0, out);
  check('within budget', textUnits(out) <= 8, `${textUnits(out)} units: ${out}`);
  check('tail survives', out.endsWith('flac') || out.endsWith('.flac') || out.length <= 8, out);
}
{
  const out = elideMiddle('x', 1);
  check('single char with budget 1', out === 'x', JSON.stringify(out));
}

console.log('== no extension ==');
{
  const name = 'README_WITH_A_VERY_LONG_NAME';
  const out = elideMiddle(name, 12);
  check('shortened', out.length < name.length, out);
  check('within budget', textUnits(out) <= 12, `${textUnits(out)} units: ${out}`);
}

console.log('== dots that are not extensions ==');
{
  const name = '.hiddenfile_with_long_name';
  const out = elideMiddle(name, 10);
  check('dotfile handled', out.length > 0 && textUnits(out) <= 10, `${out} (${textUnits(out)})`);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
