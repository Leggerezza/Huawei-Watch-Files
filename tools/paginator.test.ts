// Executable checks for text pagination. Paginator.ets has no platform imports,
// so the same source the reader compiles runs here under Node type stripping.
//
//   node --experimental-transform-types tools/paginator.test.ts
import { PageLayout, layoutPage, progressFor, unitsOf } from '../out/logic/Paginator.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

function layout(fontSize: number = 13, sidePad: number = 0): PageLayout {
  const l = new PageLayout();
  l.bodyVp = 156;
  l.sidePad = sidePad;
  l.fontSize = fontSize;
  l.lineGap = 1.55;
  return l;
}

console.log('== character widths ==');
check('CJK counts as one unit', unitsOf('中') === 1);
check('Latin is narrower', Math.abs(unitsOf('a') - 0.68) < 1e-9);
check('space is narrowest', Math.abs(unitsOf(' ') - 0.35) < 1e-9);

console.log('== page boundaries ==');
{
  const text = '中'.repeat(2000);
  const first = layoutPage(text, 0, layout());
  check('a page is produced', first.text.length > 0, `${first.text.length}`);
  check('next advances', first.next > 0 && first.next <= text.length, `${first.next}`);
  check('text is a prefix', text.startsWith(first.text));
}
{
  const empty = layoutPage('', 0, layout());
  check('empty text -> empty page', empty.text === '' && empty.next === 0);
}
{
  const text = 'x';
  const one = layoutPage(text, 0, layout());
  check('single char page', one.text === 'x' && one.next === 1, `${one.text}/${one.next}`);
  const past = layoutPage(text, 1, layout());
  check('start at the end -> empty, next stays', past.text === '' && past.next === 1);
}

console.log('== no page is lost or repeated ==');
{
  const text = ('The quick brown fox jumps over the lazy dog. ' +
    '这是一段中文，用来测试分页是否正确。\n').repeat(40);
  let start = 0;
  let pages = 0;
  let covered = '';
  while (start < text.length && pages < 500) {
    const slice = layoutPage(text, start, layout());
    if (slice.next <= start) {
      check('pagination always moves forward', false, `stuck at ${start}`);
      break;
    }
    covered += slice.text;
    start = slice.next;
    pages += 1;
  }
  check('reaches the end', start >= text.length, `stopped at ${start}/${text.length}`);
  check('pages are finite', pages > 0 && pages < 500, `${pages} pages`);
  check('every character is covered exactly once', covered === text,
    `${covered.length} vs ${text.length}`);
}

console.log('== newline handling ==');
{
  // A newline right at the start of the page must not produce an empty page.
  const text = '\n' + '中'.repeat(100);
  const page = layoutPage(text, 0, layout());
  check('leading newline still yields content', page.text.length > 0, `${page.text.length}`);
  check('forward progress', page.next > 0);
}
{
  const text = 'a\nb\nc\nd\ne\nf\ng\nh\ni\nj';
  const page = layoutPage(text, 0, layout(20, 0)); // big font -> few lines
  check('breaks near a newline when possible', page.text.endsWith('\n') || page.next === text.length,
    JSON.stringify(page.text));
}

console.log('== font size and padding shrink the page ==');
{
  const text = '中'.repeat(3000);
  const big = layoutPage(text, 0, layout(20, 0));
  const small = layoutPage(text, 0, layout(11, 0));
  check('a smaller font fits more', small.next > big.next, `${small.next} vs ${big.next}`);

  const padded = layoutPage(text, 0, layout(13, 12));
  const unpadded = layoutPage(text, 0, layout(13, 0));
  check('side padding fits less', padded.next < unpadded.next, `${padded.next} vs ${unpadded.next}`);
}

console.log('== progress ==');
{
  check('empty text is 0%', progressFor(0, 0) === 0);
  check('first page of a long text is at least 1%', progressFor(100000, 500) >= 1);
  check('last page is exactly 100%', progressFor(1000, 1000) === 100);
  check('never exceeds 100%', progressFor(1000, 5000) === 100);
  check('mid text is between', progressFor(1000, 500) === 50, `${progressFor(1000, 500)}`);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
// exitCode instead of exit(): process.exit() trips a libuv assert on Node 24/Win
process.exitCode = failures === 0 ? 0 : 1;

