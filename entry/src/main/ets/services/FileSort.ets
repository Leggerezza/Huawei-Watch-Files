import { MediaKind, Playability } from './Metadata';

/**
 * A row in the browser, and the ordering rules for a folder.
 *
 * Kept free of platform imports so the sort can be tested off-device: the order
 * of a folder is something the user notices immediately, and "folders first,
 * then names in the user's own collation" is a rule, not an accident.
 */
export class FileItem {
  name: string = '';
  /** virtual path, always starts with '/' */
  path: string = '';
  isDir: boolean = false;
  size: number = 0;
  mtime: number = 0;
  kind: MediaKind = MediaKind.OTHER;
  playable: Playability = Playability.UNKNOWN;
}

export type SortKey = 'name' | 'size' | 'time';

/** Folders first, then the chosen key in the chosen direction. */
export function sortItems(items: FileItem[], key: SortKey, asc: boolean, dirsFirst: boolean): FileItem[] {
  const out: FileItem[] = items.slice(0);
  out.sort((a: FileItem, b: FileItem) => {
    if (dirsFirst && a.isDir !== b.isDir) {
      return a.isDir ? -1 : 1;
    }
    let cmp: number = 0;
    if (key === 'size') {
      cmp = a.size - b.size;
    } else if (key === 'time') {
      cmp = a.mtime - b.mtime;
    } else {
      cmp = a.name.localeCompare(b.name, 'zh-CN');
    }
    return asc ? cmp : -cmp;
  });
  return out;
}
