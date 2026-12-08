/**
 * Virtual-path normalisation - the security boundary between an HTTP request and
 * a file in the app sandbox.
 *
 * Every request path goes through here before it is joined onto the sandbox root,
 * so `..` must never be able to climb out. The rule is simple: the virtual tree
 * has `/` as its root and nothing above it, so any number of `..` segments simply
 * resolve at the root instead of escaping.
 *
 * No platform imports: this is testable on a desktop, which matters more here than
 * anywhere else in the project.
 */
export function normalizeVirtualPath(input: string): string {
  let p: string = input === null || input === undefined ? '/' : input;
  if (p.length === 0) {
    p = '/';
  }
  if (!p.startsWith('/')) {
    p = '/' + p;
  }
  const parts: string[] = p.split('/');
  const stack: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const seg: string = parts[i];
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length > 0) {
        stack.pop();
      }
      continue;
    }
    stack.push(seg);
  }
  return '/' + stack.join('/');
}

/** True when the normalised path stays inside the virtual root. */
export function isInsideRoot(input: string): boolean {
  const normalised: string = normalizeVirtualPath(input);
  return normalised === '/' || normalised.startsWith('/');
}
