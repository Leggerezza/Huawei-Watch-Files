// Executable checks for the virtual-path normaliser. This is the boundary that
// keeps an HTTP request from reaching outside the app sandbox, so it gets more
// adversarial cases than anything else in the project.
//
//   node --experimental-transform-types tools/vfspath.test.ts
import { normalizeVirtualPath, isInsideRoot } from '../out/logic/VfsPath.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== ordinary paths ==');
check('root stays root', normalizeVirtualPath('/') === '/');
check('empty becomes root', normalizeVirtualPath('') === '/');
check('relative gains a slash', normalizeVirtualPath('a/b') === '/a/b', normalizeVirtualPath('a/b'));
check('already absolute', normalizeVirtualPath('/a/b') === '/a/b');
check('double slashes collapse', normalizeVirtualPath('//a//b//') === '/a/b', normalizeVirtualPath('//a//b//'));
check('trailing slash dropped', normalizeVirtualPath('/a/b/') === '/a/b');
check('dot segments dropped', normalizeVirtualPath('/a/./b') === '/a/b');
check('unicode name preserved', normalizeVirtualPath('/画心/张靓颖.mp3') === '/画心/张靓颖.mp3');
check('spaces preserved', normalizeVirtualPath('/a b/c d.txt') === '/a b/c d.txt');

console.log('== traversal ==');
check('single .. climbs one', normalizeVirtualPath('/a/b/../c') === '/a/c', normalizeVirtualPath('/a/b/../c'));
check('.. at root stays at root', normalizeVirtualPath('/../etc/passwd') === '/etc/passwd',
  normalizeVirtualPath('/../etc/passwd'));
check('many .. cannot escape', normalizeVirtualPath('/../../../../etc/shadow') === '/etc/shadow',
  normalizeVirtualPath('/../../../../etc/shadow'));
check('relative traversal is anchored', normalizeVirtualPath('../../x') === '/x', normalizeVirtualPath('../../x'));
check('trailing .. resolves to parent', normalizeVirtualPath('/a/b/..') === '/a', normalizeVirtualPath('/a/b/..'));
check('only .. resolves to root', normalizeVirtualPath('/..') === '/', normalizeVirtualPath('/..'));
check('dotdot inside a name is kept', normalizeVirtualPath('/a..b/c') === '/a..b/c');
check('name made of dots is kept', normalizeVirtualPath('/.../x') === '/.../x', normalizeVirtualPath('/.../x'));

console.log('== hostile input ==');
check('null-ish becomes root', normalizeVirtualPath(null as unknown as string) === '/');
check('undefined becomes root', normalizeVirtualPath(undefined as unknown as string) === '/');
check('backslash is not a separator here', normalizeVirtualPath('/a\\..\\b') === '/a\\..\\b',
  normalizeVirtualPath('/a\\..\\b'));
check('percent-encoded dots are not decoded here', normalizeVirtualPath('/%2e%2e/x') === '/%2e%2e/x',
  normalizeVirtualPath('/%2e%2e/x'));

console.log('== inside-root invariant ==');
{
  const probes = ['/', '', 'a', '/a/b', '/../../etc', '/a/../../b', '/.', '/..', null as unknown as string];
  let allInside = true;
  for (const p of probes) {
    if (!isInsideRoot(p)) {
      allInside = false;
      console.log(`    escaped: ${JSON.stringify(p)} -> ${normalizeVirtualPath(p)}`);
    }
  }
  check('every probe normalises inside the root', allInside);
  let allAbsolute = true;
  for (const p of probes) {
    if (!normalizeVirtualPath(p).startsWith('/')) {
      allAbsolute = false;
    }
  }
  check('every result is absolute', allAbsolute);
}

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
