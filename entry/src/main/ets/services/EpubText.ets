/**
 * EPUB text extraction, kept free of platform imports so it can be tested.
 *
 * An EPUB chapter is XHTML; what the reader shows is the flattened text. The
 * rules are deliberately small - drop head/style/script, turn block ends into
 * blank lines, <br> into newline, decode entities, collapse whitespace - and each
 * of them is easy to get subtly wrong, which is why they are pinned down by tests.
 */

/** Directory part of a zip-internal path; '' at the root. */
export function dirOf(path: string): string {
  const slash: number = path.lastIndexOf('/');
  return slash <= 0 ? '' : path.substring(0, slash);
}

/** Resolves an OPF-relative href against the OPF's own directory, dropping any #fragment. */
export function resolveHref(base: string, href: string): string {
  let clean: string = href;
  const hash: number = clean.indexOf('#');
  if (hash >= 0) {
    clean = clean.substring(0, hash);
  }
  if (base.length === 0) {
    return clean;
  }
  return `${base}/${clean}`;
}

/** Named and numeric HTML entities, decoder first and encoder last. */
export function decodeEntities(text: string): string {
  let out: string = text
    .replace(/&nbsp;/g, ' ')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, '\'')
    .replace(/&amp;/g, '&');
  // numeric references, decimal and hex
  out = out.replace(/&#(\d+);/g, (m: string, d: string) => String.fromCharCode(Number(d)));
  out = out.replace(/&#x([0-9a-fA-F]+);/g, (m: string, h: string) => String.fromCharCode(Number.parseInt(h, 16)));
  return out;
}

/** XHTML -> readable text: block ends become newlines, everything else drops. */
export function flattenXhtml(html: string): string {
  let text: string = html
    .replace(/<head[\s\S]*?<\/head>/gi, '')
    .replace(/<style[\s\S]*?<\/style>/gi, '')
    .replace(/<script[\s\S]*?<\/script>/gi, '');
  text = text
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/(p|div|h[1-6]|li|tr|blockquote|section|article)>/gi, '\n\n')
    .replace(/<[^>]+>/g, '');
  text = decodeEntities(text);
  text = text.replace(/\r\n?/g, '\n').replace(/[ \t\u00a0]+/g, ' ');
  text = text.replace(/ *\n */g, '\n').replace(/\n{3,}/g, '\n\n');
  return text.trim();
}
