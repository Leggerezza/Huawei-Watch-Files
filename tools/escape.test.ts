// Executable checks for the two escaping rules used by the pages the watch serves.
// A mistake here is an injection bug, so the hostile inputs are the point.
//
//   node --experimental-transform-types tools/escape.test.ts
import { esc, jsString } from '../out/logic/Escape.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== html escaping ==');
check('ampersand first', esc('a&b') === 'a&amp;b', esc('a&b'));
check('angle brackets', esc('<b>') === '&lt;b&gt;', esc('<b>'));
check('double quote', esc('say "hi"') === 'say &quot;hi&quot;', esc('say "hi"'));
check('single quote', esc("it's") === 'it&#39;s', esc("it's"));
check('all five together', esc(`&<>"'`) === '&amp;&lt;&gt;&quot;&#39;', esc(`&<>"'`));
check('plain text untouched', esc('画心-张靓颖.mp3') === '画心-张靓颖.mp3');
check('empty', esc('') === '');
check('already-escaped is escaped again (single pass only)',
  esc('&amp;') === '&amp;amp;', esc('&amp;'));

console.log('== html injection ==');
{
  const hostile = '<img src=x onerror="alert(1)">';
  const out = esc(hostile);
  check('no raw angle bracket survives', out.indexOf('<') < 0 && out.indexOf('>') < 0, out);
  check('no raw quote survives', out.indexOf('"') < 0, out);
}
{
  // A file name is what ends up on the page; this is the realistic vector.
  const name = '<script>fetch("//evil")</script>.txt';
  const out = esc(name);
  check('script tag neutralised', out.indexOf('<script') < 0, out);
}

console.log('== js escaping ==');
check('plain string is quoted', jsString('abc') === '"abc"', jsString('abc'));
check('quotes are JSON-escaped', jsString('a"b') === '"a\\"b"', jsString('a"b'));
check('backslash is JSON-escaped', jsString('a\\b') === '"a\\\\b"', jsString('a\\b'));
check('newline is JSON-escaped', jsString('a\nb') === '"a\\nb"', jsString('a\\nb'));
check('unicode preserved', jsString('画心') === '"画心"', jsString('画心'));

console.log('== script-breakout injection ==');
{
  const hostile = '</script><script>alert(1)</script>';
  const out = jsString(hostile);
  check('no literal </script', out.indexOf('</script') < 0, out);
  check('no literal < at all', out.indexOf('<') < 0, out);
  check('no literal > at all', out.indexOf('>') < 0, out);
  check('escaped form is present', out.indexOf('\\u003c') >= 0, out);
  check('still a JSON string literal', out.startsWith('"') && out.endsWith('"'), out);
}
{
  const amp = jsString('a&b');
  check('ampersand escaped', amp.indexOf('&') < 0, amp);
  check('it decodes back to the original', JSON.parse(amp.replace(/\\u003c/g, '<').replace(/\\u003e/g, '>').replace(/\\u0026/g, '&')) === 'a&b');
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
