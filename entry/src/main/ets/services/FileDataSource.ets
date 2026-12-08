import { FileItem } from './FileSort';

/**
 * LazyForEach data source for the file list.
 *
 * ForEach builds every row up front, which for a folder of several hundred photos
 * means several hundred Thumb components registered before anything is visible.
 * LazyForEach asks for an item only when it is about to be shown, so the decode
 * budget stays proportional to the screen rather than to the folder.
 *
 * The listeners are the contract the framework waits for: a reload must be
 * announced, otherwise a changed folder keeps rendering the old rows.
 */
export class FileDataSource implements IDataSource {
  private items: FileItem[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): FileItem {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const at: number = this.listeners.indexOf(listener);
    if (at >= 0) {
      this.listeners.splice(at, 1);
    }
  }

  /** Replaces the content and tells every attached list to re-read it. */
  setItems(items: FileItem[]): void {
    this.items = items;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  /** Current content, for callers that are not a LazyForEach. */
  snapshot(): FileItem[] {
    return this.items;
  }

  /** Number of attached listeners; used by the tests, not by the UI. */
  listenerCount(): number {
    return this.listeners.length;
  }
}

