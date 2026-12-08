/**
 * Escaping for the pages this app serves over HTTP.
 *
 * Two different contexts, two different rules, and getting either wrong is an
 * injection bug:
 *   - text going into HTML (element text or a quoted attribute) must be escaped
 *     for entities;
 *   - text going into a <script> block must be a JSON string with `<`, `>` and `&`
 *     neutralised, otherwise a file named `</script><img onerror=...>` breaks out.
 *
 * No platform imports, so both can be tested off-device.
 */

/** Escapes text for HTML text nodes and quoted attributes. */
export function esc(text: string): string {
  let out: string = '';
  for (let i = 0; i < text.length; i++) {
    const c: string = text.charAt(i);
    if (c === '&') {
      out += '&amp;';
    } else if (c === '<') {
      out += '&lt;';
    } else if (c === '>') {
      out += '&gt;';
    } else if (c === '"') {
      out += '&quot;';
    } else if (c === '\'') {
      out += '&#39;';
    } else {
      out += c;
    }
  }
  return out;
}

/**
 * A string literal safe to embed inside <script>: JSON, with the three characters
 * that can terminate or confuse a script block written as unicode escapes.
 */
export function jsString(text: string): string {
  return JSON.stringify(text).replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026');
}
