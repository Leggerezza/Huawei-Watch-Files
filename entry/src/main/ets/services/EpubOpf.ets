import { decodeEntities } from './EpubText';

/**
 * Reading the two XML files an EPUB needs before any chapter is loaded:
 * META-INF/container.xml (which points at the OPF) and the OPF itself (manifest +
 * spine).
 *
 * This is regex parsing rather than a real XML parser, which is why it is isolated
 * here and tested: the classic EPUB bug is walking the manifest order instead of
 * the spine order, and a package document has enough variation (prefixes,
 * self-closing tags, attributes spanning lines) to break a naive matcher.
 */

export class OpfPackage {
  title: string = '';
  author: string = '';
  /** manifest ids, parallel to hrefs */
  ids: string[] = [];
  hrefs: string[] = [];
  /** spine order, as idrefs */
  order: string[] = [];
}

/** The OPF path from container.xml, or '' when it is missing. */
export function parseContainerRoot(xml: string): string {
  const m: RegExpExecArray | null = /full-path\s*=\s*"([^"]+)"/i.exec(xml);
  if (m === null) {
    const single: RegExpExecArray | null = /full-path\s*=\s*'([^']+)'/i.exec(xml);
    return single === null ? '' : single[1].trim();
  }
  return m[1].trim();
}

function attr(tag: string, name: string): string {
  const double: RegExpExecArray | null = new RegExp(`${name}\\s*=\\s*"([^"]*)"`, 'i').exec(tag);
  if (double !== null) {
    return double[1].trim();
  }
  const single: RegExpExecArray | null = new RegExp(`${name}\\s*=\\s*'([^']*)'`, 'i').exec(tag);
  return single === null ? '' : single[1].trim();
}

/** Manifest and spine of a package document. */
export function parseOpf(opf: string): OpfPackage {
  const pkg: OpfPackage = new OpfPackage();
  const titleMatch: RegExpExecArray | null = /<dc:title[^>]*>([\s\S]*?)<\/dc:title>/i.exec(opf);
  pkg.title = titleMatch === null ? '' : decodeEntities(titleMatch[1]).trim();
  const authorMatch: RegExpExecArray | null = /<dc:creator[^>]*>([\s\S]*?)<\/dc:creator>/i.exec(opf);
  pkg.author = authorMatch === null ? '' : decodeEntities(authorMatch[1]).trim();

  const itemRe: RegExp = /<item\b[^>]*>/gi;
  let item: RegExpExecArray | null = itemRe.exec(opf);
  while (item !== null) {
    const id: string = attr(item[0], 'id');
    const href: string = attr(item[0], 'href');
    if (id.length > 0 && href.length > 0) {
      pkg.ids.push(id);
      pkg.hrefs.push(href);
    }
    item = itemRe.exec(opf);
  }

  const refRe: RegExp = /<itemref\b[^>]*>/gi;
  let ref: RegExpExecArray | null = refRe.exec(opf);
  while (ref !== null) {
    const idref: string = attr(ref[0], 'idref');
    if (idref.length > 0) {
      pkg.order.push(idref);
    }
    ref = refRe.exec(opf);
  }
  return pkg;
}

/** First h1-h3 in a chapter document, as plain text; '' when there is none. */
export function firstHeading(xhtml: string): string {
  const h: RegExpExecArray | null = /<h[1-3][^>]*>([\s\S]*?)<\/h[1-3]>/i.exec(xhtml);
  if (h === null) {
    return '';
  }
  return decodeEntities(h[1].replace(/<[^>]+>/g, '')).trim();
}
