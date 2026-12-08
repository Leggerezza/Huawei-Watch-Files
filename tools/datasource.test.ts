// Executable checks for the LazyForEach data source. The listener contract is the
// part that silently breaks a list when it is wrong, so it is worth pinning down
// even though the rendering itself needs a device.
//
//   node --experimental-transform-types tools/datasource.test.ts
import { FileDataSource } from '../out/logic/FileDataSource.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

function item(name: string, isDir: boolean = false) {
  return { name, path: `/${name}`, isDir, size: 0, mtime: 0, kind: 0, playable: 0 };
}

// Minimal stand-in for DataChangeListener: records what the source announces.
function listener(log: string[]) {
  return {
    onDataReloaded: () => { log.push('reload'); },
    onDataAdd: (index: number) => { log.push(`add:${index}`); },
    onDataDelete: (index: number) => { log.push(`delete:${index}`); },
    onDataChange: (index: number) => { log.push(`change:${index}`); },
    onDataMove: (from: number, to: number) => { log.push(`move:${from}->${to}`); }
  };
}

console.log('== basics ==');
{
  const ds = new FileDataSource();
  check('starts empty', ds.totalCount() === 0);
  ds.setItems([item('a.txt'), item('b.txt')]);
  check('count follows the data', ds.totalCount() === 2);
  check('getData returns the item', ds.getData(1).name === 'b.txt', ds.getData(1).name);
  ds.setItems([]);
  check('can be emptied', ds.totalCount() === 0);
}

console.log('== listener contract ==');
{
  const ds = new FileDataSource();
  const log: string[] = [];
  const l = listener(log);
  ds.registerDataChangeListener(l);
  check('listener registered', ds.listenerCount() === 1);
  ds.setItems([item('a')]);
  check('reload announced', log.length === 1 && log[0] === 'reload', log.join(','));
  ds.setItems([item('a'), item('b')]);
  check('second reload announced', log.length === 2, log.join(','));
  ds.unregisterDataChangeListener(l);
  check('listener removed', ds.listenerCount() === 0);
  ds.setItems([item('c')]);
  check('no announcement after removal', log.length === 2, log.join(','));
}

console.log('== duplicate registration ==');
{
  const ds = new FileDataSource();
  const log: string[] = [];
  const l = listener(log);
  ds.registerDataChangeListener(l);
  ds.registerDataChangeListener(l);
  check('registered once', ds.listenerCount() === 1, `${ds.listenerCount()}`);
  ds.setItems([item('a')]);
  check('announced once', log.length === 1, log.join(','));
}

console.log('== several listeners ==');
{
  const ds = new FileDataSource();
  const a: string[] = [];
  const b: string[] = [];
  ds.registerDataChangeListener(listener(a));
  ds.registerDataChangeListener(listener(b));
  ds.setItems([item('x')]);
  check('both notified', a.length === 1 && b.length === 1);
  ds.unregisterDataChangeListener(listener(a)); // a different object
  check('unregistering an unknown listener is a no-op', ds.listenerCount() === 2);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;

