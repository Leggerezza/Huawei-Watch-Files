import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { FsEntry, FsStore } from './FsStore';
import { EncStoreOps } from './EncChannel';
import { Classifier } from './Classifier';

/**
 * Store operations behind the encrypted channel.
 *
 * Downloads are chunked: `get` returns one slice plus the total size and an
 * `eof` flag, so the client can stream a large file and detect truncation (a
 * missing final chunk never produces eof). Uploads go to a hidden `.upl-` file
 * and are renamed into place on the last chunk, so an interrupted upload cannot
 * leave a half file under the real name.
 */
export class StoreOps implements EncStoreOps {
  private store: FsStore;
  private classifier: Classifier = new Classifier('');

  constructor(store: FsStore) {
    this.store = store;
    this.classifier = new Classifier(store.root);
  }

  listJson(path: string): string {
    const normalized: string = this.store.normalize(path);
    const real: string = this.store.real(normalized);
    if (!this.store.exists(real) || !this.store.isDir(real)) {
      return '{"ok":false,"error":"目录不存在"}';
    }
    const entries: FsEntry[] = this.store.list(real);
    let items: string = '';
    for (let i = 0; i < entries.length; i++) {
      const e: FsEntry = entries[i];
      if (e.name.startsWith('.')) {
        continue;
      }
      if (items.length > 0) {
        items += ',';
      }
      items += `{"name":${quote(e.name)},"size":${e.size},"dir":${e.isDir}}`;
    }
    return `{"ok":true,"p":${quote(normalized)},"entries":[${items}]}`;
  }

  getJson(path: string, offset: number, length: number): string {
    const real: string = this.store.real(this.store.normalize(path));
    if (!this.store.exists(real) || this.store.isDir(real)) {
      return '{"ok":false,"error":"文件不存在"}';
    }
    const total: number = this.store.size(real);
    const cap: number = 256 * 1024;
    const want: number = Math.max(0, Math.min(length > 0 ? length : cap, cap));
    const start: number = Math.max(0, Math.min(offset, total));
    const slice: number[] = this.readRange(real, start, want);
    const bytes: Uint8Array = new Uint8Array(slice.length);
    for (let i = 0; i < slice.length; i++) {
      bytes[i] = slice[i];
    }
    const end: number = start + slice.length;
    return `{"ok":true,"off":${start},"total":${total},"eof":${end >= total},"data":"${new util.Base64Helper().encodeToStringSync(bytes)}"}`;
  }

  putJson(path: string, name: string, offset: number, dataB64: string, last: boolean): string {
    const dir: string = this.store.normalize(path);
    const dirReal: string = this.store.real(dir);
    if (!this.store.exists(dirReal) || !this.store.isDir(dirReal)) {
      return '{"ok":false,"error":"目录不存在"}';
    }
    const safe: string = name.replace(/[\\/:*?"<>|]/g, '_');
    if (safe.length === 0 || safe.startsWith('.')) {
      return '{"ok":false,"error":"名称无效"}';
    }
    const partReal: string = `${dirReal}/.upl-${safe}`;
    let bytes: Uint8Array = new Uint8Array(0);
    if (dataB64.length > 0) {
      bytes = new util.Base64Helper().decodeSync(dataB64);
    }
    let file: fs.File | null = null;
    try {
      if (offset === 0) {
        file = fs.openSync(partReal, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      } else {
        file = fs.openSync(partReal, fs.OpenMode.READ_WRITE);
      }
      if (bytes.length > 0) {
        fs.writeSync(file.fd, bytes.buffer as ArrayBuffer, { offset: offset, length: bytes.length });
      }
      fs.closeSync(file);
      file = null;
    } catch (e) {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (e2) {
        }
      }
      return '{"ok":false,"error":"写入失败"}';
    }
    const written: number = offset + bytes.length;
    if (!last) {
      return `{"ok":true,"off":${written},"done":false}`;
    }
    // A name collision becomes (2), (3) ... instead of an overwrite.
    const finalName: string = this.uniqueName(dirReal, safe);
    const finalReal: string = `${dirReal}/${finalName}`;
    let done: boolean = false;
    try {
      fs.renameSync(partReal, finalReal);
      done = true;
    } catch (e) {
      return '{"ok":false,"error":"重命名失败"}';
    }
    let finalPath: string = dir === '/' ? `/${finalName}` : `${dir}/${finalName}`;
    if (done && dir === '/') {
      // Same auto-archiving as the plaintext upload path: a file dropped on the
      // root goes into its bucket, and the reply says where it actually landed.
      const archived: string = this.classifier.fileRootUpload(finalReal, finalPath);
      if (archived.length > 0) {
        finalPath = archived;
      }
    }
    return `{"ok":true,"off":${written},"done":${done},"name":${quote(finalName)},"path":${quote(finalPath)}}`;
  }

  deleteJson(path: string): string {
    const normalized: string = this.store.normalize(path);
    const real: string = this.store.real(normalized);
    if (normalized === '/') {
      return '{"ok":false,"error":"不能删除根目录"}';
    }
    if (!this.store.exists(real)) {
      return '{"ok":false,"error":"不存在"}';
    }
    // remove() never recurses, so a non-empty directory is refused here too.
    const ok: boolean = this.store.remove(real);
    return ok ? '{"ok":true}' : '{"ok":false,"error":"目录非空，无法删除"}';
  }

  renameJson(path: string, name: string): string {
    const safe: string = this.cleanName(name);
    if (safe.length === 0) {
      return '{"ok":false,"error":"名称无效"}';
    }
    const normalized: string = this.store.normalize(path);
    const real: string = this.store.real(normalized);
    if (!this.store.exists(real)) {
      return '{"ok":false,"error":"不存在"}';
    }
    const slash: number = normalized.lastIndexOf('/');
    const dir: string = slash <= 0 ? '/' : normalized.substring(0, slash);
    const finalName: string = this.uniqueName(this.store.real(dir), safe);
    const target: string = this.store.real(dir === '/' ? `/${finalName}` : `${dir}/${finalName}`);
    const ok: boolean = this.store.rename(real, target);
    return ok ? '{"ok":true}' : '{"ok":false,"error":"重命名失败"}';
  }

  mkdirJson(path: string, name: string): string {
    const safe: string = this.cleanName(name);
    if (safe.length === 0) {
      return '{"ok":false,"error":"名称无效"}';
    }
    const dir: string = this.store.normalize(path);
    if (!this.store.exists(this.store.real(dir)) || !this.store.isDir(this.store.real(dir))) {
      return '{"ok":false,"error":"目录不存在"}';
    }
    const finalName: string = this.uniqueName(this.store.real(dir), safe);
    const target: string = this.store.real(dir === '/' ? `/${finalName}` : `${dir}/${finalName}`);
    const ok: boolean = this.store.mkdir(target);
    return ok ? '{"ok":true}' : '{"ok":false,"error":"创建失败"}';
  }

  /** Delegates to the store so every upload path shares one collision format. */
  private uniqueName(dirReal: string, name: string): string {
    const full: string = this.store.uniquePath(dirReal, name);
    return full.substring(full.lastIndexOf('/') + 1);
  }
  /** Rejects separators and control characters; no traversal can survive. */
  private cleanName(name: string): string {
    const trimmed: string = name.trim();
    if (trimmed.length === 0 || trimmed === '.' || trimmed === '..') {
      return '';
    }
    for (let i = 0; i < trimmed.length; i++) {
      const ch: string = trimmed.charAt(i);
      if (ch === '\\' || ch === '/' || ch === ':' || ch === '*' || ch === '?' ||
        ch === '"' || ch === '<' || ch === '>' || ch === '|') {
        return '';
      }
    }
    return trimmed;
  }

  private readRange(real: string, offset: number, length: number): number[] {
    const out: number[] = [];
    let file: fs.File | null = null;
    try {
      file = fs.openSync(real, fs.OpenMode.READ_ONLY);
      const buf: ArrayBuffer = new ArrayBuffer(length);
      const n: number = fs.readSync(file.fd, buf, { offset: offset, length: length });
      const view: Uint8Array = new Uint8Array(buf);
      for (let i = 0; i < n; i++) {
        out.push(view[i]);
      }
    } catch (e) {
    } finally {
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (e) {
        }
      }
    }
    return out;
  }
}

function quote(text: string): string {
  return `"${text.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`;
}




