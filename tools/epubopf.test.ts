// Executable checks for the EPUB package parsing: container.xml, the OPF manifest
// and the spine order. The spine-order rule is the one that silently reorders a
// book if it is wrong, so the fixture puts the manifest in a different order.
//
//   node --experimental-transform-types tools/epubopf.test.ts
import { parseContainerRoot, parseOpf, firstHeading } from '../out/logic/EpubOpf.ts';

let failures = 0;

function check(name: string, condition: boolean, detail: string = ''): void {
  if (condition) {
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.log(`  FAIL  ${name} ${detail}`);
  }
}

const CONTAINER = `<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>`;

const OPF = `<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="uid">urn:uuid:1234</dc:identifier>
    <dc:title>三体 &amp; 黑暗森林</dc:title>
    <dc:creator>刘慈欣</dc:creator>
    <dc:language>zh</dc:language>
  </metadata>
  <manifest>
    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>`;

const OPF_SINGLE_QUOTES = `<package>
  <metadata><dc:title>Quoted</dc:title></metadata>
  <manifest><item id='a' href='a.xhtml' media-type='application/xhtml+xml'/></manifest>
  <spine><itemref idref='a'/></spine>
</package>`;

console.log('== container.xml ==');
check('rootfile found', parseContainerRoot(CONTAINER) === 'OEBPS/content.opf', parseContainerRoot(CONTAINER));
check('single-quoted rootfile', parseContainerRoot(`<rootfile full-path='a/b.opf'/>`) === 'a/b.opf');
check('missing rootfile', parseContainerRoot('<container></container>') === '');
check('empty input', parseContainerRoot('') === '');

console.log('== opf metadata ==');
{
  const p = parseOpf(OPF);
  check('title decoded', p.title === '三体 & 黑暗森林', p.title);
  check('author', p.author === '刘慈欣', p.author);
  check('identifiers are not titles', p.title.indexOf('urn:uuid') < 0);
}

console.log('== manifest ==');
{
  const p = parseOpf(OPF);
  check('three items', p.ids.length === 3, `${p.ids.length}`);
  check('ids in document order', p.ids.join(',') === 'cover,ch2,ch1', p.ids.join(','));
  check('hrefs parallel to ids', p.hrefs[2] === 'text/ch1.xhtml', p.hrefs[2]);
  check('nested folders kept', p.hrefs[1] === 'text/ch2.xhtml', p.hrefs[1]);
}

console.log('== spine order wins over manifest order ==');
{
  const p = parseOpf(OPF);
  check('spine lists two', p.order.length === 2, `${p.order.length}`);
  check('spine order is ch1 then ch2', p.order.join(',') === 'ch1,ch2', p.order.join(','));
  // Resolving through the manifest must produce ch1 first even though ch2 is
  // declared earlier there - the bug this guards against.
  const resolved = p.order.map((id) => p.hrefs[p.ids.indexOf(id)]).join(',');
  check('resolved reading order', resolved === 'text/ch1.xhtml,text/ch2.xhtml', resolved);
}

console.log('== single quotes and odd spacing ==');
{
  const p = parseOpf(OPF_SINGLE_QUOTES);
  check('single-quoted attributes parsed', p.ids.length === 1 && p.hrefs[0] === 'a.xhtml',
    `${p.ids.length}/${p.hrefs[0]}`);
  check('spine still found', p.order.join(',') === 'a');
}
{
  const p = parseOpf(`<package><manifest>
    <item
      id="x"
      href="x.xhtml"
      media-type="application/xhtml+xml"/>
  </manifest><spine><itemref idref="x"/></spine></package>`);
  check('attributes across lines', p.ids.length === 1 && p.hrefs[0] === 'x.xhtml', `${p.ids.length}`);
}

console.log('== broken packages ==');
{
  check('empty opf', parseOpf('').order.length === 0);
  const p = parseOpf('<package><manifest><item href="no-id.xhtml"/></manifest><spine><itemref idref="missing"/></spine></package>');
  check('item without id ignored', p.ids.length === 0, `${p.ids.length}`);
  check('dangling idref kept in order', p.order.join(',') === 'missing');
}

console.log('== chapter heading ==');
check('h1 text', firstHeading('<h1>第一章 曙光</h1>') === '第一章 曙光');
check('h2 with nested markup', firstHeading('<h2><span>第二章</span> 星海</h2>') === '第二章 星海',
  firstHeading('<h2><span>第二章</span> 星海</h2>'));
check('entities decoded', firstHeading('<h1>A &amp; B</h1>') === 'A & B');
check('no heading', firstHeading('<p>text</p>') === '');
check('h4 is not used', firstHeading('<h4>nope</h4>') === '');

console.log(`\n${failures === 0 ? 'ALL PASS' : failures + ' FAILED'}`);
process.exitCode = failures === 0 ? 0 : 1;
