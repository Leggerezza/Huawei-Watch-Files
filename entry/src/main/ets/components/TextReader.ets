import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { acquireScreen, releaseScreen } from '../services/ScreenKeeper';
import { ReadingState, loadReading, saveReading } from '../services/ReadingProgress';
import { vibrator } from '@kit.SensorServiceKit';
import { EpubBook, EpubChapter, loadEpub } from '../services/Epub';
import { TextCache } from '../services/MediaCache';
import { PageLayout, PageSlice, layoutPage, progressFor } from '../services/Paginator';
import { hilog } from '@kit.PerformanceAnalysisKit';


const MAX_BYTES: number = 2 * 1024 * 1024;
const CHUNK: number = 64 * 1024;
// The inscribed square is 330 px (165 vp) on a 466 px circle. Everything the
// reader needs is here: the text owns this square, chrome lives in the ears.
const BODY_VP: number = 156;

/**
 * Plain-text reader.
 *
 * Layout rule (from the user): the inscribed square belongs to the text and
 * nothing else. The back button sits in the top ear, A-/A+ in the left/right
 * ears, the page counter in the bottom ear - none of them take a pixel from
 * the page.
 *
 * Only TXT for now: chunked read, BOM/UTF-16/GBK detection, column-unit
 * pagination, font size 9-20 vp, crown + swipe + tap paging.
 */
@Component
export struct TextReader {
  @Prop realPath: string;
  @Prop name: string;
  @Prop fileSize: number;
  onClose: () => void = () => {
  };

  @State content: string = '';
  @State pageStart: number = 0;
  @State pageIndex: number = 0;
  @State pageTextState: string = '';
  @State progress: number = 0;
  @State menuOpen: boolean = false;
  /** EPUB chapters: titles for the table of contents and their text offsets. */
  private chapterTitles: string[] = [];
  private chapterStarts: number[] = [];
  @State lineGap: number = 1.55;
  @State sidePad: number = 0;
  @State showProgress: boolean = true;
  @State showToc: boolean = false;
  @State fontSize: number = 13;
  @State error: string = '';
  @State encoding: string = 'utf-8';

  private crownAccum: number = 0;
  private crownLockUntil: number = 0;
  /** offsets of visited pages, so "previous page" is exact */
  private starts: number[] = [0];
  private ctx: common.UIAbilityContext | null = null;
  private saveTimer: number = -1;
  private nextStart: number = 0;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.ctx = ctx;
    acquireScreen(ctx);
    this.load();
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus('reader-root');
      } catch (e) {
      }
    }, 200);
  }

  aboutToDisappear(): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    this.saveNow();
    releaseScreen();
  }

  private scheduleSave(): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.saveNow();
    }, 600);
  }

  private saveNow(): void {
    const ctx: common.UIAbilityContext | null = this.ctx;
    if (ctx === null || this.content.length === 0) {
      return;
    }
    const st: ReadingState = new ReadingState();
    st.offset = this.pageStart;
    st.fontSize = this.fontSize;
    saveReading(ctx, this.realPath, st);
  }

  private readAll(): number[] {
    const out: number[] = [];
    let file: fs.File | null = null;
    try {
      file = fs.openSync(this.realPath, fs.OpenMode.READ_ONLY);
      let offset: number = 0;
      while (offset < MAX_BYTES) {
        const want: number = Math.min(CHUNK, MAX_BYTES - offset);
        const buf: ArrayBuffer = new ArrayBuffer(want);
        const n: number = fs.readSync(file.fd, buf, { offset: offset, length: want });
        if (n <= 0) {
          break;
        }
        const bytes: Uint8Array = new Uint8Array(buf);
        for (let i = 0; i < n; i++) {
          out.push(bytes[i]);
        }
        offset += n;
        if (n < want) {
          break;
        }
      }
    } catch (e) {
      this.error = `读取失败: ${(e as Error).message}`;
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

  private decode(bytes: number[]): string {
    if (bytes.length === 0) {
      return '';
    }
    let enc: string = 'utf-8';
    let start: number = 0;
    if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) {
      enc = 'utf-8';
      start = 3;
    } else if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) {
      enc = 'utf-16le';
      start = 2;
    } else if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) {
      enc = 'utf-16be';
      start = 2;
    }
    const body: Uint8Array = new Uint8Array(bytes.length - start);
    for (let i = start; i < bytes.length; i++) {
      body[i - start] = bytes[i];
    }
    this.encoding = enc;
    try {
      return util.TextDecoder.create(enc).decodeToString(body);
    } catch (e) {
      try {
        this.encoding = 'gbk';
        return util.TextDecoder.create('gbk').decodeToString(body);
      } catch (e2) {
        this.encoding = 'utf-8(强制)';
        return util.TextDecoder.create('utf-8').decodeToString(body);
      }
    }
  }

  private async load(): Promise<void> {
    const key: string = this.realPath;
    const ctx: common.UIAbilityContext | null = this.ctx;
    // EPUB is a zip, so it must be unpacked BEFORE any text decoding: decoding it
    // as text filled content with binary garbage, which made the old
    // `content.length === 0` guard false and the book never opened.
    if (this.realPath.toLowerCase().endsWith('.epub') && ctx !== null) {
      const book: EpubBook = await loadEpub(this.realPath, ctx.cacheDir);
      if (!book.ok) {
        this.error = book.error;
        return;
      }
      this.content = book.text;
      this.chapterTitles = [];
      this.chapterStarts = [];
      for (let i = 0; i < book.chapters.length; i++) {
        const chapter: EpubChapter = book.chapters[i];
        this.chapterTitles.push(chapter.title.length > 0 ? chapter.title : `第 ${i + 1} 章`);
        this.chapterStarts.push(chapter.start);
      }
    } else {
      const cached: string | undefined = TextCache.instance().get(key);
      if (cached !== undefined) {
        this.content = cached;
      } else {
        const bytes: number[] = this.readAll();
        if (this.error.length > 0) {
          return;
        }
        this.content = this.decode(bytes).replace(/\r\n/g, '\n').replace(/\r/g, '\n');
        TextCache.instance().put(key, this.content);
      }
    }
    let offset: number = 0;
    if (ctx !== null) {
      const st: ReadingState = await loadReading(ctx, key);
      this.fontSize = Math.min(20, Math.max(9, st.fontSize));
      offset = Math.max(0, Math.min(this.content.length, st.offset));
    }
    // Rebuild the page starts up to the saved offset instead of pretending the
    // saved page is page one: with starts = [0] the reader could never turn
    // back after reopening, because pageIndex was already 0.
    this.starts = [0];
    let start: number = 0;
    let guard: number = 0;
    while (start < offset && guard < 20000) {
      const next: number = this.layoutPage(start).next;
      if (next <= start) {
        break;
      }
      start = next;
      if (start <= offset) {
        this.starts.push(start);
      }
      guard += 1;
    }
    // `start` is the first page at or past the saved offset. If it overshot,
    // step back to the page that contains the offset - including when that is
    // the very first page, which is why this does not require starts.length > 1.
    if (start > offset) {
      if (this.starts.length > 1) {
        this.starts.pop();
      }
      start = this.starts[this.starts.length - 1];
    }
    this.pageIndex = this.starts.length - 1;
    this.renderFrom(start);
  }

  /** Pagination lives in services/Paginator so it can be tested off-device. */
  private layout(): PageLayout {
    const layout: PageLayout = new PageLayout();
    layout.bodyVp = BODY_VP;
    layout.sidePad = this.sidePad;
    layout.fontSize = this.fontSize;
    layout.lineGap = this.lineGap;
    return layout;
  }

  private layoutPage(start: number): PageSlice {
    return layoutPage(this.content, start, this.layout());
  }


  /** Jumps to a chapter start and restarts the page history from there. */
  private jumpTo(start: number): void {
    if (this.content.length === 0) {
      return;
    }
    const at: number = Math.max(0, Math.min(this.content.length, start));
    this.starts = [at];
    this.pageIndex = 0;
    this.renderFrom(at);
    this.scheduleSave();
  }
  private renderFrom(start: number): void {
    const slice: PageSlice = this.layoutPage(start);
    this.pageStart = start;
    this.pageTextState = slice.text;
    this.nextStart = slice.next;
    // Progress is the end of this page, not its start: measuring from the start
    // meant the final page reported 99% and 100% could never appear.
    this.progress = progressFor(this.content.length, slice.next);
    this.scheduleSave();
  }

  private changeFont(delta: number): void {
    const next: number = Math.min(20, Math.max(9, this.fontSize + delta));
    if (next === this.fontSize) {
      return;
    }
    this.fontSize = next;
    this.renderFrom(this.pageStart);
  }

  private turn(delta: number): void {
    if (this.content.length === 0) {
      return;
    }
    if (delta > 0) {
      if (this.nextStart >= this.content.length) {
        return;
      }
      this.starts.push(this.nextStart);
      this.pageIndex = this.starts.length - 1;
      this.renderFrom(this.nextStart);
    } else {
      if (this.pageIndex <= 0) {
        return;
      }
      this.pageIndex -= 1;
      this.starts = this.starts.slice(0, this.pageIndex + 1);
      this.renderFrom(this.starts[this.pageIndex]);
    }
  }

  /** One short tick per crown notch: the wheel is invisible, the tick is not. */
  private tick(): void {
    try {
      vibrator.startVibration({ type: 'time', duration: 8 },
        { id: 0, usage: 'physicalFeedback' }).catch(() => {
      });
    } catch (e) {
    }
  }

  private layoutPageArgs(): void {
  }
  private onCrown(event: CrownEvent): void {
    if (Date.now() < this.crownLockUntil) {
      return;
    }
    this.crownAccum += event.degree;
    if (this.crownAccum > 12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 220;
      this.tick();
      this.turn(1);
    } else if (this.crownAccum < -12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 220;
      this.tick();
      this.turn(-1);
    }
  }

  @Builder
  earButton(label: string, fontSize: number, action: () => void) {
    Text(label)
      .fontSize(fontSize)
      .fontColor('#93C5FD')
      .width(40)
      .height(40)
      .textAlign(TextAlign.Center)
      .backgroundColor('#1B2130')
      .borderRadius(20)
      .onClick(() => {
        action();
      })
  }

  @Builder
  menuRow(label: string, value: string, onLeft: () => void, onRight: () => void) {
    Row() {
      Text('‹')
        .fontSize(14)
        .fontColor('#93C5FD')
        .width(18)
        .height(22)
        .textAlign(TextAlign.Center)
      Column() {
        Text(`${label} ${value}`)
          .fontSize(11)
          .fontColor('#E5E7EB')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Center)
      Text('›')
        .fontSize(14)
        .fontColor('#93C5FD')
        .width(18)
        .height(22)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height(26)
    // The whole row is the target: tapping its left half steps back, its right
    // half steps forward. A 22 px arrow is too small a target on a watch.
    .onClick((event: ClickEvent) => {
      if (event.x < 75) {
        onLeft();
      } else {
        onRight();
      }
    })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // --- the page: exactly the inscribed square, nothing else ---
      Column() {
        Text(this.pageTextState)
          .fontSize(this.fontSize)
          .lineHeight(this.fontSize * this.lineGap)
          .fontColor('#E5E7EB')
          .width('100%')
          .padding({ left: this.sidePad, right: this.sidePad })
          .textAlign(TextAlign.Start)
      }
      .width(BODY_VP)
      .height(BODY_VP)
      .clip(true)
      .alignItems(HorizontalAlign.Start)
      .gesture(
        PanGesture({ fingers: 1, distance: 16 })
          .onActionEnd((event: GestureEvent) => {
            if (event.offsetY < -28) {
              this.tick();
              this.turn(1);
            } else if (event.offsetY > 28) {
              this.tick();
              this.turn(-1);
            }
          })
      )
      .onClick((event: ClickEvent) => {
        if (this.menuOpen) {
          this.tick();
          this.menuOpen = false;
          return;
        }
        if (event.y < 50) {
          this.turn(-1);
        } else if (event.y > 115) {
          this.turn(1);
        } else {
          // Centre tap opens the menu: swipes turn pages and the crown scrolls,
          // so the tap is the only free gesture left.
          this.tick();
          this.menuOpen = true;
        }
      })

      // --- ears: back on top, A-/A+ on the sides, page counter at the bottom ---
      Column() {
        Text('‹')
          .fontSize(22)
          .fontColor('#93C5FD')
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130')
          .borderRadius(18)
          .onClick(() => {
            this.onClose();
          })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 4 })
      .hitTestBehavior(HitTestMode.Transparent)

      Row() {
        this.earButton('A-', 13, () => {
          this.changeFont(-1);
        })
        this.earButton('A+', 13, () => {
          this.changeFont(1);
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 2, right: 2 })
      .hitTestBehavior(HitTestMode.Transparent)

      Column() {
        Text(this.showProgress ? `第 ${this.pageIndex + 1} 页 · ${this.progress}%` : `第 ${this.pageIndex + 1} 页`)
          .fontSize(10)
          .fontColor('#93C5FD')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .padding({ bottom: 8 })
      .hitTestBehavior(HitTestMode.Transparent)

      // --- menu: centre tap opens it, 关闭 closes it ---
      // --- table of contents (EPUB only): tap a chapter to jump there ---
      if (this.showToc) {
        Column({ space: 2 }) {
          Text('目录')
            .fontSize(11)
            .fontColor('#93C5FD')
          List() {
            ForEach(this.chapterTitles, (title: string, index: number) => {
              ListItem() {
                Text(title.length > 0 ? title : `第 ${index + 1} 章`)
                  .fontSize(12)
                  .fontColor('#E5E7EB')
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .padding({ top: 4, bottom: 4 })
                  .onClick(() => {
                    this.jumpTo(this.chapterStarts[index]);
                    this.showToc = false;
                  })
              }
            }, (title: string, index: number) => `${index}-${title}`)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          Text('返回')
            .fontSize(11)
            .fontColor('#FCA5A5')
            .width(96)
            .height(22)
            .textAlign(TextAlign.Center)
            .backgroundColor('#1B2130')
            .borderRadius(11)
            .onClick(() => {
              this.showToc = false;
            })
        }
        .width('100%')
        .height('100%')
        .padding({ left: 40, right: 40, top: 40, bottom: 24 })
        .backgroundColor('#0B0E14')
      }
      if (this.menuOpen) {
        Column({ space: 2 }) {
          this.menuRow('字号', `${this.fontSize}`, () => {
            this.changeFont(1);
          }, () => {
            this.changeFont(-1);
          })
          this.menuRow('行距', this.lineGap < 1.45 ? '紧凑' : (this.lineGap < 1.7 ? '标准' : '宽松'),
            () => {
              this.lineGap = this.lineGap < 1.45 ? 1.55 : (this.lineGap < 1.7 ? 1.8 : 1.35);
              this.renderFrom(this.pageStart);
            }, () => {
              this.lineGap = this.lineGap > 1.7 ? 1.55 : (this.lineGap > 1.45 ? 1.35 : 1.8);
              this.renderFrom(this.pageStart);
            })
          this.menuRow('边距', this.sidePad === 0 ? '小' : (this.sidePad < 10 ? '中' : '大'),
            () => {
              this.sidePad = this.sidePad === 0 ? 6 : (this.sidePad < 10 ? 12 : 0);
              this.renderFrom(this.pageStart);
            }, () => {
              this.sidePad = this.sidePad > 10 ? 6 : (this.sidePad > 0 ? 0 : 12);
              this.renderFrom(this.pageStart);
            })
          this.menuRow('进度', this.showProgress ? '显示' : '隐藏', () => {
            this.showProgress = !this.showProgress;
          }, () => {
            this.showProgress = !this.showProgress;
          })
          if (this.chapterStarts.length > 0) {
            Row() {
              Text(`目录（${this.chapterStarts.length}）`)
                .fontSize(11)
                .fontColor('#E5E7EB')
            }
            .width('100%')
            .height(22)
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              this.menuOpen = false;
              this.showToc = true;
            })
          }          Text('关闭')
            .fontSize(11)
            .fontColor('#FCA5A5')
            .width(96)
            .height(22)
            .textAlign(TextAlign.Center)
            .backgroundColor('#1B2130')
            .borderRadius(11)
            .margin({ top: 2 })
            .onClick(() => {
              this.menuOpen = false;
            })
        }
        .width(150)
        .padding(6)
        .backgroundColor('#151922')
        .borderRadius(10)
        .border({ width: 1, color: '#2B3446' })
      }

      if (this.error.length > 0) {
        Column({ space: 6 }) {
          Text('📄')
            .fontSize(22)
          Text(this.error)
            .fontSize(10)
            .fontColor('#FCA5A5')
            .textAlign(TextAlign.Center)
            .padding({ left: 40, right: 40 })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B0E14')
    .id('reader-root')
    .focusable(true)
    .defaultFocus(true)
    .focusOnTouch(true)
    .onDigitalCrown((event: CrownEvent) => {
      this.onCrown(event);
    })
  }
}











