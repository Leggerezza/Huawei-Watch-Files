// Executable checks for EPUB text extraction: what the reader actually shows.
//
//   node --experimental-transform-types tools/epubtext.test.ts
import { decodeEntities, dirOf, flattenXhtml, resolveHref } from '../out/logic/EpubText.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

console.log('== entities ==');
check('nbsp becomes space', decodeEntities('a&nbsp;b') === 'a b', decodeEntities('a&nbsp;b'));
check('lt/gt', decodeEntities('&lt;b&gt;') === '<b>', decodeEntities('&lt;b&gt;'));
check('quotes', decodeEntities('&quot;x&quot; &apos;y&apos;') === '"x" \'y\'');
check('amp is decoded last', decodeEntities('&amp;lt;') === '&lt;', decodeEntities('&amp;lt;'));
check('decimal reference', decodeEntities('&#20013;') === '中', decodeEntities('&#20013;'));
check('hex reference', decodeEntities('&#x4E2D;') === '中', decodeEntities('&#x4E2D;'));
check('unknown entity is left alone', decodeEntities('&bogus;') === '&bogus;');

console.log('== xhtml flattening ==');
check('tags removed', flattenXhtml('<p>hello</p>') === 'hello', JSON.stringify(flattenXhtml('<p>hello</p>')));
check('paragraphs separated by a blank line',
  flattenXhtml('<p>one</p><p>two</p>') === 'one\n\ntwo', JSON.stringify(flattenXhtml('<p>one</p><p>two</p>')));
check('br becomes a newline', flattenXhtml('a<br/>b') === 'a\nb', JSON.stringify(flattenXhtml('a<br/>b')));
check('script is dropped',
  flattenXhtml('<p>a</p><script>alert(1)</script><p>b</p>') === 'a\n\nb',
  JSON.stringify(flattenXhtml('<p>a</p><script>alert(1)</script><p>b</p>')));
check('style is dropped', flattenXhtml('<style>p{color:red}</style><p>x</p>') === 'x');
check('head is dropped', flattenXhtml('<head><title>t</title></head><p>x</p>') === 'x');
check('entities decoded inside text', flattenXhtml('<p>a &amp; b</p>') === 'a & b');
check('whitespace collapsed', flattenXhtml('<p>a    b\tc</p>') === 'a b c', JSON.stringify(flattenXhtml('<p>a    b\tc</p>')));
check('no more than one blank line', flattenXhtml('<p>a</p><p></p><p></p><p>b</p>') === 'a\n\nb',
  JSON.stringify(flattenXhtml('<p>a</p><p></p><p></p><p>b</p>')));
check('leading and trailing whitespace trimmed', flattenXhtml('  <p> x </p>  ') === 'x');
check('list items become blocks', flattenXhtml('<li>a</li><li>b</li>') === 'a\n\nb',
  JSON.stringify(flattenXhtml('<li>a</li><li>b</li>')));
check('chinese text survives', flattenXhtml('<p>中文段落</p>') === '中文段落');
check('empty input', flattenXhtml('') === '');

console.log('== href resolution ==');
check('dirOf root', dirOf('content.opf') === '', JSON.stringify(dirOf('content.opf')));
check('dirOf nested', dirOf('OEBPS/content.opf') === 'OEBPS', dirOf('OEBPS/content.opf'));
check('dirOf deep', dirOf('a/b/c.opf') === 'a/b', dirOf('a/b/c.opf'));
check('resolve at root', resolveHref('', 'ch1.xhtml') === 'ch1.xhtml');
check('resolve under a dir', resolveHref('OEBPS', 'ch1.xhtml') === 'OEBPS/ch1.xhtml');
check('fragment dropped', resolveHref('OEBPS', 'ch1.xhtml#part2') === 'OEBPS/ch1.xhtml',
  resolveHref('OEBPS', 'ch1.xhtml#part2'));
check('fragment only becomes empty', resolveHref('OEBPS', '#top') === 'OEBPS/', resolveHref('OEBPS', '#top'));

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
