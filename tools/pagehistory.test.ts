// Executable checks for the reader's page history. PageHistory.ets has no platform
// imports, so the exact navigation rules the reader uses run here.
//
//   node --experimental-transform-types tools/pagehistory.test.ts
import { PageHistory } from '../out/logic/PageHistory.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

// A book where every page is exactly 100 characters.
const PAGE = 100;
const layout = (start: number): number => Math.min(start + PAGE, 1000);

console.log('== fresh book ==');
{
  const h = new PageHistory();
  check('starts at offset 0', h.current() === 0);
  check('page number 0 means 第 1 页', h.pageNumber() === 0);
  check('cannot go back', h.canBack() === false);
}

console.log('== forward ==');
{
  const h = new PageHistory();
  check('forward to page 2', h.forward(100) === true);
  check('now at 100', h.current() === 100);
  check('page number 1', h.pageNumber() === 1);
  check('can go back', h.canBack() === true);
  h.forward(200);
  check('page 3', h.current() === 200);
  check('forward must advance', h.forward(200) === false, 'accepted a non-advancing page');
}

console.log('== back discards the pages ahead ==');
{
  const h = new PageHistory();
  h.forward(100);
  h.forward(200);
  h.forward(300);
  check('at 300', h.current() === 300);
  check('back to 200', h.back() === true && h.current() === 200);
  check('back to 100', h.back() === true && h.current() === 100);
  check('back to 0', h.back() === true && h.current() === 0);
  check('no further back', h.back() === false && h.current() === 0);
  check('history truncated', h.visited() === 1, `${h.visited()}`);
  // Going forward after back must not resurrect the old page 3.
  h.forward(100);
  check('forward after back lands on the new page', h.current() === 100);
  check('history is 2 pages', h.visited() === 2, `${h.visited()}`);
}

console.log('== jumping resets ==');
{
  const h = new PageHistory();
  h.forward(100);
  h.forward(200);
  h.reset(700);
  check('jump lands on the target', h.current() === 700);
  check('history restarted', h.visited() === 1 && h.pageNumber() === 0);
  check('cannot go back from a jump', h.canBack() === false);
}

console.log('== rebuild after reopening at a saved offset ==');
{
  const h = new PageHistory();
  const start = h.rebuild(450, 1000, layout);
  check('lands on the page containing 450', start === 400, `${start}`);
  check('current matches', h.current() === 400);
  check('history covers the pages before it', h.visited() === 5, `${h.visited()}`);
  check('can go back (the old bug: it could not)', h.canBack() === true);
  check('page number is 4', h.pageNumber() === 4, `${h.pageNumber()}`);
  h.back();
  check('back from the rebuilt page works', h.current() === 300, `${h.current()}`);
}

console.log('== rebuild edge cases ==');
{
  const h = new PageHistory();
  check('offset 0 keeps the first page', h.rebuild(0, 1000, layout) === 0 && h.visited() === 1);
}
{
  const h = new PageHistory();
  check('offset beyond the text is clamped', h.rebuild(5000, 1000, layout) === 900,
    `${h.rebuild(5000, 1000, layout)}`);
}
{
  const h = new PageHistory();
  // A paginator that cannot advance must not loop forever.
  const stuck = h.rebuild(500, 1000, (start: number) => start);
  check('stuck paginator does not hang', stuck === 0, `${stuck}`);
}

console.log('== a full read-through ==');
{
  const h = new PageHistory();
  let guard = 0;
  while (guard < 50) {
    const next = layout(h.current());
    if (next >= 1000) {
      break;
    }
    if (!h.forward(next)) {
      break;
    }
    guard += 1;
  }
  check('reached the last page', h.current() === 900, `${h.current()}`);
  check('ten pages visited', h.visited() === 10, `${h.visited()}`);
  let backs = 0;
  while (h.back()) {
    backs += 1;
  }
  check('can walk all the way back', backs === 9 && h.current() === 0, `${backs}`);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
