// Executable checks for LRC parsing. LrcParse has no platform imports, so the
// same file the watch compiles runs here under Node type stripping.
//
//   node --experimental-transform-types tools/lrc.test.ts
import { parseLrc, lrcPathFor } from '../out/logic/LrcParse.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== path pairing ==');
check('mp3 -> lrc', lrcPathFor('/Audio/song.mp3') === '/Audio/song.lrc', lrcPathFor('/Audio/song.mp3'));
check('dotted name keeps the stem', lrcPathFor('/Audio/a.b.mp3') === '/Audio/a.b.lrc');
check('no extension gets one', lrcPathFor('/Audio/song') === '/Audio/song.lrc');
check('nested dir', lrcPathFor('/x/y/z.m4a') === '/x/y/z.lrc');

console.log('== timestamps ==');
{
  const l = parseLrc('[00:01.50]hello\n[00:02.25]world');
  check('two lines parsed', l.lines.length === 2, `${l.lines.length}`);
  check('hundredths', l.lines[0].timeMs === 1500, `${l.lines[0].timeMs}`);
  check('quarter second', l.lines[1].timeMs === 2250, `${l.lines[1].timeMs}`);
  check('text kept', l.lines[0].text === 'hello', l.lines[0].text);
}
{
  const l = parseLrc('[01:02.5]tenths');
  check('tenths become 500 ms', l.lines[0].timeMs === 62500, `${l.lines[0].timeMs}`);
}
{
  const l = parseLrc('[01:02.345]millis');
  check('three digits are milliseconds', l.lines[0].timeMs === 62345, `${l.lines[0].timeMs}`);
}
{
  const l = parseLrc('[00:00]no fraction');
  check('missing fraction is zero', l.lines[0].timeMs === 0, `${l.lines[0].timeMs}`);
}

console.log('== one line, several stamps ==');
{
  const l = parseLrc('[00:10.00][00:20.00]chorus');
  check('two entries', l.lines.length === 2, `${l.lines.length}`);
  check('first at 10 s', l.lines[0].timeMs === 10000);
  check('second at 20 s', l.lines[1].timeMs === 20000);
  check('same text', l.lines[0].text === l.lines[1].text && l.lines[0].text === 'chorus');
}

console.log('== ordering and noise ==');
{
  const l = parseLrc('[00:30.00]third\n[ti:title]\n[00:10.00]first\n[00:20.00]second');
  check('metadata tags skipped', l.lines.length === 3, `${l.lines.length}`);
  check('sorted by time', l.lines[0].timeMs === 10000 && l.lines[2].timeMs === 30000,
    `${l.lines.map((x) => x.timeMs).join(',')}`);
}
{
  const l = parseLrc('[ar:artist]\n[by:editor]');
  check('no timed lines -> not ok', l.ok === false);
  check('but the array is empty, not undefined', l.lines.length === 0);
}

console.log('== lookup ==');
{
  const l = parseLrc('[00:00.00]a\n[00:05.00]b\n[00:10.00]c');
  check('before the first line is -1', l.indexAt(-1) === -1);
  check('exactly on a line', l.indexAt(5000) === 1);
  check('between lines uses the earlier one', l.indexAt(7500) === 1);
  check('past the last line uses the last', l.indexAt(999999) === 2);
}

console.log('== real file shape ==');
{
  const text = '[00:00.00]歌词测试开始\r\n[00:01.50]第一句：手表上的歌词\r\n[00:03.00]第二句：按时间同步\r\n';
  const l = parseLrc(text);
  check('CRLF handled', l.lines.length === 3, `${l.lines.length}`);
  check('first text intact', l.lines[0].text === '歌词测试开始', l.lines[0].text);
  check('ok flag set', l.ok === true);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
// exitCode instead of exit(): process.exit() trips a libuv assert on Node 24/Win
process.exitCode = failures === 0 ? 0 : 1;

