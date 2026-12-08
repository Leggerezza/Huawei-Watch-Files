// Executable check for the play-queue semantics.
//
// PlaybackQueue has no ArkUI or @kit imports, so it runs as-is under Node's type
// stripping: the same source the watch compiles, not a copy.
//
//   node --experimental-transform-types out/test/queue.test.ts
import { PlaybackQueue, PlayMode } from '../out/logic/PlaybackQueue.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

function queue(count: number, start: number = 0): PlaybackQueue {
  const q = new PlaybackQueue();
  const paths: string[] = [];
  for (let i = 0; i < count; i++) {
    paths.push(`/Audio/t${i}.mp3`);
  }
  q.setPaths(paths, start);
  return q;
}

console.log('== sequence ==');
{
  const q = queue(3);
  check('starts on the first track', q.current() === '/Audio/t0.mp3', q.current());
  check('advance moves forward', q.advance(true) === '/Audio/t1.mp3');
  check('advance again', q.advance(true) === '/Audio/t2.mp3');
  check('auto at the end stops (no wrap)', q.advance(true) === '', 'got a track at the end');
  check('manual skip wraps to the first', q.advance(false) === '/Audio/t0.mp3');
  check('position is 1-based', q.position() === 1);
}

console.log('== repeat one ==');
{
  const q = queue(3);
  q.cycleMode(); // SEQUENCE -> REPEAT_ONE
  check('mode is repeat one', q.getMode() === PlayMode.REPEAT_ONE);
  check('auto repeats the same track', q.advance(true) === '/Audio/t0.mp3');
  check('still the same after another auto', q.advance(true) === '/Audio/t0.mp3');
  check('manual skip still moves on', q.advance(false) === '/Audio/t1.mp3');
}

console.log('== shuffle ==');
{
  const q = queue(5);
  q.cycleMode();
  q.cycleMode(); // REPEAT_ONE -> SHUFFLE
  check('mode is shuffle', q.getMode() === PlayMode.SHUFFLE);
  let repeats = 0;
  let previous = q.current();
  for (let i = 0; i < 50; i++) {
    const next = q.advance(true);
    if (next === previous) {
      repeats += 1;
    }
    if (next.length === 0) {
      check('shuffle never returns an empty track', false);
      break;
    }
    previous = next;
  }
  check('shuffle does not repeat the current track', repeats === 0, `repeated ${repeats} times`);
}

console.log('== single track ==');
{
  const q = queue(1);
  check('one track: auto repeat is off, so it stops', q.advance(true) === '', 'expected empty');
  check('one track: manual skip returns the same', q.advance(false) === '/Audio/t0.mp3');
}

console.log('== empty queue ==');
{
  const q = new PlaybackQueue();
  check('empty: current is empty', q.current() === '');
  check('empty: advance is empty', q.advance(true) === '');
  check('empty: size is 0', q.size() === 0);
}

console.log('== back ==');
{
  const q = queue(3, 2);
  check('back from the last to the middle', q.back() === '/Audio/t1.mp3');
  check('back again', q.back() === '/Audio/t0.mp3');
  check('back wraps to the last', q.back() === '/Audio/t2.mp3');
}

console.log('== select ==');
{
  const q = queue(4);
  check('select an explicit track', q.select(3) === '/Audio/t3.mp3');
  check('out of range keeps the current', q.select(99) === '/Audio/t3.mp3');
  check('mode cycles back to sequence', q.cycleMode() === PlayMode.REPEAT_ONE);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
// exitCode instead of exit(): process.exit() trips a libuv assert on Node 24/Win
process.exitCode = failures === 0 ? 0 : 1;


