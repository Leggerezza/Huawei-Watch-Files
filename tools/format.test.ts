// Executable checks for the strings the user actually reads: clock and file size.
// Format.ets has no platform imports, so it runs here unchanged.
//
//   node --experimental-transform-types tools/format.test.ts
import { fmtClock, fmtSize } from '../out/logic/Format.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== clock ==');
check('zero', fmtClock(0) === '0:00', fmtClock(0));
check('negative is zero, never -0:01', fmtClock(-500) === '0:00', fmtClock(-500));
check('NaN is zero', fmtClock(Number.NaN) === '0:00', fmtClock(Number.NaN));
check('under a second', fmtClock(900) === '0:00', fmtClock(900));
check('one second', fmtClock(1000) === '0:01', fmtClock(1000));
check('under ten seconds is padded', fmtClock(9000) === '0:09', fmtClock(9000));
check('ten seconds', fmtClock(10000) === '0:10', fmtClock(10000));
check('one minute', fmtClock(60000) === '1:00', fmtClock(60000));
check('ninety seconds', fmtClock(90500) === '1:30', fmtClock(90500));
check('past ten minutes', fmtClock(605000) === '10:05', fmtClock(605000));
check('exactly one hour keeps minutes', fmtClock(3600000) === '1:00:00', fmtClock(3600000));
check('hour with seconds', fmtClock(3671000) === '1:01:11', fmtClock(3671000));
check('duration like a real song', fmtClock(432000) === '7:12', fmtClock(432000));

console.log('== size ==');
check('negative is unknown', fmtSize(-1) === '?', fmtSize(-1));
check('zero', fmtSize(0) === '0 B', fmtSize(0));
check('bytes', fmtSize(999) === '999 B', fmtSize(999));
check('exactly 1 KB', fmtSize(1024) === '1.0 KB', fmtSize(1024));
check('1.4 MB image', fmtSize(1468006) === '1.4 MB', fmtSize(1468006));
check('25 MB bucket', fmtSize(26214400) === '25.0 MB', fmtSize(26214400));
check('just under 1 GB stays MB', fmtSize(1073741823) === '1024.0 MB', fmtSize(1073741823));
check('1 GB uses two decimals', fmtSize(1073741824) === '1.00 GB', fmtSize(1073741824));
check('2.5 GB', fmtSize(2684354560) === '2.50 GB', fmtSize(2684354560));

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
