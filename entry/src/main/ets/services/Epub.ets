import { fileIo as fs } from '@kit.CoreFileKit';
import { decodeEntities, dirOf, flattenXhtml, resolveHref } from './EpubText';
import { zlib } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * EPUB reader source, first stage (E1): unpack, read the package document, and
 * flatten the spine into plain text chapters that the existing paginator can
 * render without knowing anything about EPUB.
 *
 * Deliberately text-only for now: images, CSS and per-chapter pagination are a
 * later stage. The structure kept here (chapter list with byte offsets into the
 * flattened text) is what the TOC stage will build on.
 */
export class EpubChapter {
  title: string = '';
  /** Offset of this chapter inside the flattened book text. */
  start: number = 0;
  length: number = 0;
}

export class EpubBook {
  ok: boolean = false;
  error: string = '';
  title: string = '';
  author: string = '';
  text: string = '';
  chapters: EpubChapter[] = [];
}

function readText(path: string): string {
  let file: fs.File | null = null;
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    const size: number = fs.statSync(path).size;
    const buf: ArrayBuffer = new ArrayBuffer(size);
    const n: number = fs.readSync(file.fd, buf, { offset: 0, length: size });
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf).slice(0, n));
  } catch (e) {
    return '';
  } finally {
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }
}



function attr(tag: string, name: string): string {
  const m: RegExpExecArray | null = new RegExp(`${name}\\s*=\\s*"([^"]*)"`, 'i').exec(tag);
  return m === null ? '' : m[1];
}

/** Reads spine items in order and concatenates them into one text. */
export async function loadEpub(epubPath: string, outDir: string): Promise<EpubBook> {
  const book: EpubBook = new EpubBook();
  try {
    const target: string = `${outDir}/epub`;
    if (fs.accessSync(target)) {
      fs.rmdirSync(target);
    }
    fs.mkdirSync(target);
    await zlib.decompressFile(epubPath, target);

    const container: string = readText(`${target}/META-INF/container.xml`);
    if (container.length === 0) {
      book.error = '缺少 container.xml';
      return book;
    }
    const rootMatch: RegExpExecArray | null = /full-path\s*=\s*"([^"]+)"/i.exec(container);
    if (rootMatch === null) {
      book.error = 'container.xml 中没有 rootfile';
      return book;
    }
    const opfPath: string = rootMatch[1];
    const opf: string = readText(`${target}/${opfPath}`);
    if (opf.length === 0) {
      book.error = 'OPF 读取失败';
      return book;
    }
    const opfDir: string = dirOf(opfPath);

    const titleMatch: RegExpExecArray | null = /<dc:title[^>]*>([\s\S]*?)<\/dc:title>/i.exec(opf);
    book.title = titleMatch === null ? '' : decodeEntities(titleMatch[1]).trim();
    const authorMatch: RegExpExecArray | null = /<dc:creator[^>]*>([\s\S]*?)<\/dc:creator>/i.exec(opf);
    book.author = authorMatch === null ? '' : decodeEntities(authorMatch[1]).trim();

    // manifest: id -> href
    const ids: string[] = [];
    const hrefs: string[] = [];
    const itemRe: RegExp = /<item\b[^>]*>/gi;
    let item: RegExpExecArray | null = itemRe.exec(opf);
    while (item !== null) {
      const tag: string = item[0];
      const id: string = attr(tag, 'id');
      const href: string = attr(tag, 'href');
      if (id.length > 0 && href.length > 0) {
        ids.push(id);
        hrefs.push(href);
      }
      item = itemRe.exec(opf);
    }

    // spine: ordered idrefs
    const order: string[] = [];
    const refRe: RegExp = /<itemref\b[^>]*>/gi;
    let ref: RegExpExecArray | null = refRe.exec(opf);
    while (ref !== null) {
      const idref: string = attr(ref[0], 'idref');
      if (idref.length > 0) {
        order.push(idref);
      }
      ref = refRe.exec(opf);
    }

    let text: string = '';
    for (let i = 0; i < order.length; i++) {
      const idx: number = ids.indexOf(order[i]);
      if (idx < 0) {
        continue;
      }
      const rel: string = resolveHref(opfDir, hrefs[idx]);
      const doc: string = readText(`${target}/${rel}`);
      if (doc.length === 0) {
        continue;
      }
      // The chapter name is the first heading in the document, if any.
      let name: string = '';
      const h: RegExpExecArray | null = /<h[1-3][^>]*>([\s\S]*?)<\/h[1-3]>/i.exec(doc);
      if (h !== null) {
        name = decodeEntities(h[1].replace(/<[^>]+>/g, '')).trim();
      }
      if (name.length === 0) {
        name = `第 ${i + 1} 节`;
      }
      const body: string = flattenXhtml(doc);
      if (body.length === 0) {
        continue;
      }
      const chapter: EpubChapter = new EpubChapter();
      chapter.title = name;
      chapter.start = text.length;
      const block: string = `${name}\n\n${body}\n\n`;
      text += block;
      chapter.length = block.length;
      book.chapters.push(chapter);
    }

    if (text.length === 0) {
      book.error = '这本书没有可读的章节';
      return book;
    }
    book.text = text;
    book.ok = true;
    hilog.info(0x0100, 'Epub', 'loaded %{public}d chapters, %{public}d chars', book.chapters.length, text.length);
    return book;
  } catch (e) {
    book.error = `解析失败: ${(e as Error).message}`;
    hilog.warn(0x0100, 'Epub', 'failed %{public}s', book.error);
    return book;
  }
}


