import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { promptAction } from '@kit.ArkUI';
import { ArcList, ArcListItem, LengthMetrics } from '@kit.ArkUI';
import { ServerHub, ServerStatus } from '../services/ServerHub';
import { FsStore } from '../services/FsStore';
import { FileItem, FileListView, FileViewKind, BucketStat } from '../services/FileListView';
import { fmtSize } from '../services/Format';
import { elideMiddle } from '../services/Elide';
import { FileDataSource } from '../services/FileDataSource';
import { PlaybackQueue } from '../services/PlaybackQueue';
import { MediaKind, Playability, extensionOf } from '../services/Metadata';
import { getLocalIpv4 } from '../services/NetInfo';
import { probeBackgroundModes } from '../services/BackgroundProbe';
import { ImageViewer } from '../components/ImageViewer';
import { Thumb } from '../components/Thumb';
import { AudioViewer } from '../components/AudioViewer';
import { VideoViewer } from '../components/VideoViewer';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { vibrator } from '@kit.SensorServiceKit';
import { preferences } from '@kit.ArkData';
import { acquireScreen, releaseScreen } from '../services/ScreenKeeper';
import { BackgroundKeeper } from '../services/BackgroundKeeper';
import { TextReader } from '../components/TextReader';

// 466x466 px at density 2 => 233x233 vp of layout space.
// Round screen: only the inscribed circle is visible, so the safe square is
// 330 px (x,y inside 68..398). Fixed chrome keeps ~42 vp of side padding; the
// list uses the wider band around the vertical centre.
const ROW_VP: number = 22;
const TAB_VP: number = 18;
const HEADER_VP: number = 22;
const TOP_PAD_VP: number = 30;
const BOTTOM_PAD_VP: number = 24;
const SIDE_PAD_VP: number = 42;
const ROW_PAD_VP: number = 28;
const BUCKETS: string[] = ['Images', 'Videos', 'Audio', 'Documents', 'Archives', 'Others'];
// Audio is routed by extension as well as by sniffed kind: a file whose head
// says nothing (a stray space in the name, an exotic container) must still open
// the player rather than a toast.
const AUDIO_EXTENSIONS: string[] = ['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus', 'amr', 'wma', 'ape', 'alac'];

function two(n: number): string {
  return `${n}`.padStart(2, '0');
}

function iconOf(item: FileItem): string {
  if (item.isDir) {
    return '📁';
  }
  if (item.kind === MediaKind.IMAGE) {
    return '🖼';
  }
  if (item.kind === MediaKind.VIDEO) {
    return '🎬';
  }
  if (item.kind === MediaKind.AUDIO || AUDIO_EXTENSIONS.indexOf(extensionOf(item.name)) >= 0) {
    return '🎵';
  }
  if (item.kind === MediaKind.TEXT || item.kind === MediaKind.DOCUMENT) {
    return '📄';
  }
  if (item.kind === MediaKind.ARCHIVE) {
    return '🗜';
  }
  return '📦';
}

function bucketIcon(name: string): string {
  if (name === 'Images') {
    return '🖼';
  }
  if (name === 'Videos') {
    return '🎬';
  }
  if (name === 'Audio') {
    return '🎵';
  }
  if (name === 'Documents') {
    return '📄';
  }
  if (name === 'Archives') {
    return '🗜';
  }
  return '📦';
}

function shortName(name: string, max: number): string {
  return name.length <= max ? name : `${name.substring(0, max - 2)}…`;
}

function playLabel(p: Playability): string {
  if (p === Playability.SYSTEM) {
    return '可播放';
  }
  if (p === Playability.UNSUPPORTED) {
    return '仅存储';
  }
  if (p === Playability.MAYBE) {
    return '待验证';
  }
  return '';
}

@Entry
@Component
struct Index {
  @State tab: number = 0;
  @State tick: number = 0;
  @State buckets: BucketStat[] = [];
  @State items: FileItem[] = [];
  /** vm.path is not observable, so the header reads this instead. */
  @State canGoUp: boolean = false;
  /** index of the visible page, so a tap on the Swiper knows what it hit */
  @State filter: string = '';
  @State title: string = '分类';
  @State loading: boolean = false;
  @State note: string = '';
  // navigation
  @State screen: string = 'browse';
  @State imageList: FileItem[] = [];
  @State audioList: FileItem[] = [];
  @State videoList: FileItem[] = [];
  @State videoIndex: number = 0;
  @State audioIndex: number = 0;
  /** The real queue: modes, shuffle history and the current index live here. */
  private queue: PlaybackQueue = new PlaybackQueue();
  @State playMode: number = 0;
  /** 列表 / 网格：缩略图墙只在文件夹里有意义。 */
  @State gridMode: boolean = false;
  /** Multi-select: long-press a row to start, tap to toggle. */
  @State selecting: boolean = false;
  @State selectedPaths: string[] = [];
  /** Which listing the current selection belongs to; a change cancels it. */
  private lastListKey: string = '';
  /** Lazy source for the grid; the row list keeps ForEach for now. */
  private fileSource: FileDataSource = new FileDataSource();
  @State imageIndex: number = 0;
  @State openName: string = '';
  @State openReal: string = '';
  @State openSize: number = 0;
  // overlays
  @State detailPath: string = '';
  @State inputMode: string = '';
  @State inputValue: string = '';
  @State inputTarget: string = '';
  @State moveMode: string = '';
  // transport
  @State running: boolean = false;
  @State busy: boolean = false;
  @State ip: string = '0.0.0.0';
  @State ftpRunning: boolean = false;
  @State ftpPort: number = 0;
  @State ftpUser: string = '';
  @State ftpPass: string = '';
  @State httpPort: number = 0;
  @State httpCode: string = '';
  @State clients: number = 0;
  @State logLines: string[] = [];

  private vm: FileListView | null = null;
  private store: FsStore | null = null;
  private hub: ServerHub | null = null;
  private started: boolean = false;
  private netWatchOn: boolean = false;
  private keeper: BackgroundKeeper = new BackgroundKeeper();
  @State keepAlive: boolean = false;
  private placeholder: FileDataPlaceholder = new FileDataPlaceholder();
  private crownAccum: number = 0;
  private crownLockUntil: number = 0;

  /**
   * The watch drops Wi-Fi when the screen sleeps, which kills transfers. Keep the
   * display on for as long as this page is visible (it is reference counted, so
   * the readers and viewers still work).
   */
  /** The crown only works while this page holds focus; take it back on return. */
  private grabFocus(): void {
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus('home-root');
      } catch (e) {
      }
    }, 80);
  }
  onPageShow(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    acquireScreen(ctx);
    if (!this.netWatchOn) {
      this.netWatchOn = true;
      this.watchNetwork();
    }
    this.grabFocus();
  }

  onPageHide(): void {
    hilog.info(0x0100, 'WatchPage', 'page hide');
    this.netWatchOn = false;
    releaseScreen();
  }
  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const store: FsStore = new FsStore(ctx.filesDir);
    store.ensureRoot();
    this.store = store;
    const vm: FileListView = new FileListView(store);
    vm.onChange = () => {
      this.tick = this.tick + 1;
      // A selection belongs to one listing: entering another folder (or another
      // tab) must not leave marks pointing at paths that are no longer on screen,
      // because 删除 would then act on files the user can no longer see.
      const here: string = `${vm.kind}:${vm.path}:${vm.filter}`;
      if (this.selecting && here !== this.lastListKey) {
        this.cancelSelecting();
      }
      this.lastListKey = here;
      // Rows carry TransitionEffect.OPACITY, so the diff animates instead of
      // snapping: a deleted file fades out and the rest close the gap.
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.buckets = vm.buckets;
        this.items = vm.data.snapshot();
        this.loading = vm.loading;
      });
      this.fileSource.setItems(this.items);
      this.canGoUp = vm.kind === FileViewKind.DIR && vm.path !== '/';
      this.note = vm.note;
      this.filter = vm.filter;
    };
    this.vm = vm;
    vm.open(FileViewKind.BUCKETS, '/', '');

    const hub: ServerHub = new ServerHub();
    hub.onStatus = (st: ServerStatus) => {
      this.running = st.running;
      this.ftpRunning = st.ftpRunning;
      this.ftpPort = st.ftpPort;
      this.ftpUser = st.ftpUser;
      this.ftpPass = st.ftpPass;
      this.httpPort = st.httpPort;
      this.httpCode = st.httpCode;
      if (st.ip.length > 0) {
        this.ip = st.ip;
      }
    };
    hub.onLog = (msg: string) => this.pushLog(msg);
    this.hub = hub;
    this.autoStart();
  }

  aboutToDisappear(): void {
    const hub: ServerHub | null = this.hub;
    this.hub = null;
    if (hub !== null) {
      hub.stop();
    }
  }

  private pushLog(line: string): void {
    const now: Date = new Date();
    const next: string[] = this.logLines.slice(0);
    next.push(`${two(now.getHours())}:${two(now.getMinutes())}:${two(now.getSeconds())} ${line}`);
    while (next.length > 3) {
      next.shift();
    }
    this.logLines = next;
  }

  private async autoStart(): Promise<void> {
    const hub: ServerHub | null = this.hub;
    if (hub === null || this.started) {
      return;
    }
    this.started = true;
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.ip = await getLocalIpv4();
    // Reuse the port from the previous run: a port that changes on every start
    // turns the URL the user saved into a dead link.
    let savedPort: number = 0;
    try {
      const store: preferences.Preferences = await preferences.getPreferences(ctx, 'watch_net');
      savedPort = await store.get('httpPort', 0) as number;
    } catch (e) {
    }
    await hub.start(ctx.filesDir, this.ip, this.loadAsset(ctx, 'noble.js'),
      this.loadAsset(ctx, 'enc-client.js'), savedPort);
    try {
      const store: preferences.Preferences = await preferences.getPreferences(ctx, 'watch_net');
      await store.put('httpPort', hub.status().httpPort);
      await store.flush();
    } catch (e) {
    }
    // Wi-Fi often finishes connecting after the servers are up, and a server
    // bound before that reports 0.0.0.0 forever. Keep asking, then restart once
    // the address is real so the reported URL matches where it listens.
    if (this.ip.length === 0 || this.ip === '0.0.0.0') {
      this.watchIp(hub, ctx);
    }
    probeBackgroundModes(ctx);
    await this.acquireKeepAlive();
  }

  /** Polls for a real IPv4 address and restarts the servers onto it. */
  private async watchIp(hub: ServerHub, ctx: common.UIAbilityContext): Promise<void> {
    for (let i = 0; i < 20; i++) {
      await new Promise<void>((resolve) => setTimeout(() => resolve(), 3000));
      const ip: string = await getLocalIpv4();
      if (ip.length > 0 && ip !== '0.0.0.0') {
        this.ip = ip;
        await hub.stop();
        await hub.start(ctx.filesDir, ip, this.loadAsset(ctx, 'noble.js'),
          this.loadAsset(ctx, 'enc-client.js'));
        this.pushLog(`网络就绪，地址 ${ip}`);
        return;
      }
    }
    this.pushLog('未获取到 IP：请确认手表已连接 Wi-Fi');
  }

  /** Silent audio keeps the process alive while backgrounded - the only mode the watch grants. */
  private async toggleKeepAlive(): Promise<void> {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (this.keeper.isRunning()) {
      await this.keeper.stop(ctx);
      this.keepAlive = false;
      this.pushLog('后台保活已关闭');
      return;
    }
    const ok: boolean = await this.keeper.start(ctx);
    this.keepAlive = ok;
    this.pushLog(ok ? '后台保活已开启（静音播放，耗电略增）' : '后台保活启动失败');
  }

  /** Watches for the address changing or disappearing while the page is open. */
  private async watchNetwork(): Promise<void> {
    while (this.netWatchOn) {
      await new Promise<void>((resolve) => setTimeout(() => resolve(), 10000));
      if (!this.netWatchOn) {
        return;
      }
      const ip: string = await getLocalIpv4();
      const missing: boolean = ip.length === 0 || ip === '0.0.0.0';
      if (missing && this.ip !== '') {
        this.ip = '';
        this.pushLog('网络已断开');
      } else if (!missing && ip !== this.ip) {
        this.ip = ip;
        this.pushLog(`网络地址变为 ${ip}`);
      }
    }
  }
  private async acquireKeepAlive(): Promise<void> {    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: ctx.abilityInfo.bundleName, abilityName: ctx.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, backgroundTaskManager.BackgroundMode.DATA_TRANSFER, agent);
      this.pushLog('后台保活已开启');
    } catch (e) {
      this.pushLog('保活不可用（设备不支持连续任务）');
    }
  }

  /** The AES-GCM bundle is a rawfile; the server serves it at /enc.js. */
  private loadAsset(ctx: common.UIAbilityContext, name: string): string {
    try {
      const data: Uint8Array = ctx.resourceManager.getRawFileContentSync(name);
      return util.TextDecoder.create('utf-8').decodeToString(data);
    } catch (e) {
      return '';
    }
  }

  /** FTP is plaintext; enabling it is an explicit, warned choice. */
  private confirmFtp(): void {
    AlertDialog.show({
      title: '开启 FTP?',
      // Kept to short lines: the round panel clips the corners of a wide
      // AlertDialog, and the longer wording lost its right half on the watch.
      message: '不加密，同网络可被看到。\n仅限可信局域网，用完即停。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '开启',
        fontColor: '#FCA5A5',
        action: () => {
          this.enableFtp();
        }
      }
    });
  }

  private async enableFtp(): Promise<void> {
    const hub: ServerHub | null = this.hub;
    if (hub === null) {
      return;
    }
    try {
      await hub.startFtp();
      this.pushLog('FTP 已开启（明文）');
    } catch (e) {
      this.pushLog('FTP 启动失败');
    }
  }

  private async disableFtp(): Promise<void> {
    const hub: ServerHub | null = this.hub;
    if (hub !== null) {
      await hub.stopFtp();
      this.pushLog('FTP 已停止');
    }
  }

  /** Never show 0.0.0.0: either a real address or an actionable hint. */
  private addrText(): string {
    if (this.ip.length === 0 || this.ip === '0.0.0.0') {
      return '网络已断开：请检查手表 Wi-Fi';
    }
    return this.ip;
  }
  private async toggleServer(): Promise<void> {
    const hub: ServerHub | null = this.hub;
    if (hub === null || this.busy) {
      return;
    }
    this.busy = true;
    try {
      if (this.running) {
        await hub.stop();
      } else {
        const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await hub.start(ctx.filesDir, this.ip, this.loadAsset(ctx, 'noble.js'), this.loadAsset(ctx, 'enc-client.js'));
      }
    } catch (e) {
      this.pushLog(`失败: ${(e as Error).message}`);
    } finally {
      this.busy = false;
    }
  }

  private async switchTab(index: number): Promise<void> {
    this.tab = index;
    this.detailPath = '';
    const vm: FileListView | null = this.vm;
    if (vm === null) {
      return;
    }
    if (index === 0) {
      this.title = '分类';
      await vm.open(FileViewKind.BUCKETS, '/', '');
    } else if (index === 1) {
      this.title = '目录';
      await vm.open(FileViewKind.DIR, '/', '');
    } else if (index === 2) {
      this.title = '最近';
      await vm.open(FileViewKind.RECENT, '/', '');
    }
  }

  private async onRowTap(item: FileItem): Promise<void> {
    const vm: FileListView | null = this.vm;
    if (vm === null) {
      return;
    }
    if (item.isDir) {
      this.title = item.path;
      await vm.enter(item);
      return;
    }
    if (item.kind === MediaKind.IMAGE) {
      const items: FileItem[] = vm.data.snapshot();
      const images: FileItem[] = [];
      for (let i = 0; i < items.length; i++) {
        if (!items[i].isDir && items[i].kind === MediaKind.IMAGE) {
          images.push(items[i]);
        }
      }
      this.imageList = images;
      let at: number = 0;
      for (let i = 0; i < images.length; i++) {
        if (images[i].path === item.path) {
          at = i;
        }
      }
      this.imageIndex = at;
      this.openCurrentImage();
      return;
    }
    if (item.kind === MediaKind.VIDEO || this.isVideoExt(item.name)) {
      const items: FileItem[] = vm.data.snapshot();
      const clips: FileItem[] = [];
      for (let i = 0; i < items.length; i++) {
        if (!items[i].isDir && (items[i].kind === MediaKind.VIDEO || this.isVideoExt(items[i].name))) {
          clips.push(items[i]);
        }
      }
      this.videoList = clips;
      let at: number = 0;
      for (let i = 0; i < clips.length; i++) {
        if (clips[i].path === item.path) {
          at = i;
        }
      }
      this.videoIndex = at;
      this.openCurrentVideo();
      return;
    }
    if (item.kind === MediaKind.AUDIO || this.isAudioExt(item.name)) {
      hilog.info(0x0100, 'WatchAudio', 'tap audio %{public}s', item.path);
      const items: FileItem[] = vm.data.snapshot();
      const tracks: FileItem[] = [];
      for (let i = 0; i < items.length; i++) {
        if (!items[i].isDir && (items[i].kind === MediaKind.AUDIO || this.isAudioExt(items[i].name))) {
          tracks.push(items[i]);
        }
      }
      this.audioList = tracks;
      let at: number = 0;
      for (let i = 0; i < tracks.length; i++) {
        if (tracks[i].path === item.path) {
          at = i;
        }
      }
      this.queue.setPaths(this.audioPaths(tracks), at);
      this.audioIndex = this.queue.currentIndex();
      this.openCurrentAudio();
      return;
    }
    const ext: string = extensionOf(item.name);
    // epub is a document but the reader opens it (unpack + flatten), so it has to
    // be routed here; it used to fall through to the toast because only plain
    // text extensions were listed.
    if (ext === 'txt' || ext === 'md' || ext === 'log' || ext === 'epub' ||
      ext === 'csv' || ext === 'json' || ext === 'xml' || ext === 'ini' || ext === 'yaml' ||
      ext === 'yml') {
      this.openName = item.name;
      this.openReal = this.store === null ? '' : this.store.real(item.path);
      this.openSize = item.size;
      this.openScreen('text');
      return;
    }
    promptAction.showToast({ message: `${item.name}  ${playLabel(item.playable)}`, duration: 1500 });
  }

  private openCurrentImage(): void {
    if (this.imageList.length === 0 || this.store === null) {
      return;
    }
    const item: FileItem = this.imageList[this.imageIndex];
    this.openName = item.name;
    this.openReal = this.store.real(item.path);
    this.openSize = item.size;
    this.openScreen('image');
  }

  private async openBucketAt(name: string): Promise<void> {
    const vm: FileListView | null = this.vm;
    if (vm !== null) {
      this.title = name;
      await vm.openBucket(name);
    }
  }

  private isVideoExt(name: string): boolean {
    const ext: string = extensionOf(name);
    return ext === 'mp4' || ext === 'm4v' || ext === 'mov' || ext === 'mkv' || ext === 'webm' || ext === 'ts';
  }

  private openCurrentVideo(): void {
    if (this.videoList.length === 0 || this.store === null) {
      return;
    }
    const item: FileItem = this.videoList[this.videoIndex];
    this.openName = item.name;
    this.openReal = this.store.real(item.path);
    this.openSize = item.size;
    this.openScreen('video');
  }

  private stepVideo(delta: number): void {
    if (this.videoList.length === 0) {
      return;
    }
    const next: number = (this.videoIndex + delta + this.videoList.length) % this.videoList.length;
    this.videoIndex = next;
    this.openCurrentVideo();
  }

  /** One short vibration per wheel notch: the wheel is invisible, the tick is not. */
  private hapticTick(): void {
    // The platform's own detent preset: a bare 8 ms 'time' vibration is below
    // what the motor can produce and is not felt at all.
    try {
      vibrator.startVibration({ type: 'preset', effectId: 'haptic.clock.timer' },
        { id: 0, usage: 'physicalFeedback' })
        .catch((err: Error) => {
          hilog.warn(0x0100, 'WatchHaptic', 'preset failed: %{public}s', err.message);
          vibrator.startVibration({ type: 'time', duration: 20 },
            { id: 0, usage: 'physicalFeedback' }).catch(() => {
          });
        });
    } catch (e) {
      hilog.warn(0x0100, 'WatchHaptic', 'tick threw: %{public}s', `${(e as Error).message}`);
    }
  }

  /**
   * Haptic only. ArcList scrolls itself under the crown (the official watch
   * samples rely on that), so this listener must not move anything - it just
   * gives every notch a tick, which is the part the user can actually feel.
   */
  private crownHaptic(event: CrownEvent): void {
    if (event.degree === 0 || Date.now() < this.crownLockUntil) {
      return;
    }
    this.crownAccum += Math.abs(event.degree);
    if (this.crownAccum >= 6) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 90;
      this.hapticTick();
    }
  }

  private isAudioExt(name: string): boolean {
    return AUDIO_EXTENSIONS.indexOf(extensionOf(name)) >= 0;
  }

  /** Real path of the image `delta` steps away in the current image list. */
  private neighborReal(delta: number): string {    const store: FsStore | null = this.store;
    if (store === null || this.imageList.length < 2) {
      return '';
    }
    const idx: number = (this.imageIndex + delta + this.imageList.length) % this.imageList.length;
    return store.real(this.imageList[idx].path);
  }

  private stepImage(delta: number): void {
    if (this.imageList.length === 0) {
      return;
    }
    const next: number = (this.imageIndex + delta + this.imageList.length) % this.imageList.length;
    this.imageIndex = next;
    this.openCurrentImage();
  }

  private openCurrentAudio(): void {
    if (this.audioList.length === 0 || this.store === null) {
      return;
    }
    const item: FileItem = this.audioList[this.audioIndex];
    this.openName = item.name;
    this.openReal = this.store.real(item.path);
    this.openSize = item.size;
    this.openScreen('audio');
  }

  /** 0 = 顺序, 1 = 单曲循环, 2 = 随机. */
  private static readonly MODE_LABELS: string[] = ['顺序', '单曲', '随机'];

  /** Queue titles for the playlist screen; the name is what the user recognises. */
  /** Every full-screen viewer enters with the same short fade-scale. */
  private openScreen(next: string): void {
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.screen = next;
    });
  }

  private closeScreen(): void {
    this.getUIContext().animateTo({ duration: 150, curve: Curve.EaseIn }, () => {
      this.screen = 'browse';
    });
    this.grabFocus();
  }
  private audioNames(): string[] {
    const names: string[] = [];
    for (let i = 0; i < this.audioList.length; i++) {
      names.push(this.audioList[i].name);
    }
    return names;
  }
  /** Real paths, the only thing the queue stores. */
  private audioPaths(tracks: FileItem[]): string[] {
    const paths: string[] = [];
    for (let i = 0; i < tracks.length; i++) {
      paths.push(this.store === null ? '' : this.store.real(tracks[i].path));
    }
    return paths;
  }

  private modeLabel(): string {
    return Index.MODE_LABELS[this.queue.getMode() as number];
  }

  private cycleMode(): void {
    this.playMode = this.queue.cycleMode() as number;
  }

  /**
   * The queue decides what plays next; this only maps the request onto it.
   * `auto` means the track ended by itself.
   */
  private stepAudio(delta: number, auto: boolean = false): void {
    if (this.audioList.length === 0) {
      return;
    }
    const before: number = this.queue.currentIndex();
    const path: string = delta > 0 ? this.queue.advance(auto) : (delta < 0 ? this.queue.back() : '');
    if (path.length === 0) {
      return; // end of the queue, or nothing to go back to
    }
    if (this.queue.currentIndex() === before && !auto) {
      return;
    }
    this.audioIndex = this.queue.currentIndex();
    this.openCurrentAudio();
  }

  /**
   * The file the detail sheet acts on.
   *
   * Resolved by path, not by index: after the list moved to ArcList the sheet is
   * opened with `detailPath = item.path`, and the old index was never set - so the
   * sheet used to act on the wrong row (or on null) instead of the tapped file.
   */
  private currentDetail(): FileItem | null {
    if (this.detailPath.length === 0) {
      return null;
    }
    for (let i = 0; i < this.items.length; i++) {
      if (this.items[i].path === this.detailPath) {
        return this.items[i];
      }
    }
    return null;
  }

  private refreshList(): void {
    const vm: FileListView | null = this.vm;
    if (vm === null) {
      return;
    }
    vm.invalidate();
    vm.refresh();
  }

  // ------------------------------------------------------------- multi-select

  private isSelected(path: string): boolean {
    return this.selectedPaths.indexOf(path) >= 0;
  }

  private toggleSelect(path: string): void {
    const at: number = this.selectedPaths.indexOf(path);
    if (at >= 0) {
      this.selectedPaths.splice(at, 1);
    } else {
      this.selectedPaths.push(path);
    }
    if (this.selectedPaths.length === 0) {
      this.selecting = false;
    }
  }

  private startSelecting(path: string): void {
    this.selecting = true;
    this.detailPath = '';
    if (!this.isSelected(path)) {
      this.selectedPaths.push(path);
    }
  }

  private cancelSelecting(): void {
    this.selecting = false;
    this.selectedPaths = [];
  }

  /** Confirms, then removes every selected path in one go. */
  private confirmDeleteSelected(): void {
    if (this.selectedPaths.length === 0) {
      return;
    }
    const count: number = this.selectedPaths.length;
    AlertDialog.show({
      title: '删除所选',
      message: `将删除 ${count} 项，此操作不可撤销`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#FCA5A5',
        action: () => {
          this.doDeleteSelected();
        }
      }
    });
  }

  private async doDeleteSelected(): Promise<void> {
    const store: FsStore | null = this.store;
    if (store === null) {
      return;
    }
    let failed: number = 0;
    for (let i = 0; i < this.selectedPaths.length; i++) {
      if (!store.removeTree(store.real(this.selectedPaths[i]))) {
        failed += 1;
      }
    }
    const removed: number = this.selectedPaths.length - failed;
    this.cancelSelecting();
    this.refreshList();
    promptAction.showToast({
      message: failed === 0 ? `已删除 ${removed} 项` : `已删除 ${removed} 项，${failed} 项失败`,
      duration: 1800
    });
  }
  private async doDelete(item: FileItem): Promise<void> {
    const store: FsStore | null = this.store;
    if (store === null) {
      return;
    }
    const ok: boolean = store.removeTree(store.real(item.path));
    this.detailPath = '';
    this.refreshList();
    promptAction.showToast({ message: ok ? '已删除' : '删除失败', duration: 1500 });
  }

  private async doRename(item: FileItem, newName: string): Promise<void> {
    const store: FsStore | null = this.store;
    if (store === null || newName.length === 0) {
      return;
    }
    const idx: number = item.path.lastIndexOf('/');
    const dir: string = idx <= 0 ? '/' : item.path.substring(0, idx);
    const dst: string = dir === '/' ? `/${newName}` : `${dir}/${newName}`;
    const ok: boolean = store.rename(store.real(item.path), store.real(dst));
    this.detailPath = '';
    this.refreshList();
    promptAction.showToast({ message: ok ? '已重命名' : '重命名失败', duration: 1500 });
  }

  private async doCopyMove(item: FileItem, bucket: string, copy: boolean): Promise<void> {
    const store: FsStore | null = this.store;
    if (store === null) {
      return;
    }
    const dirReal: string = store.real(`/${bucket}`);
    if (!store.exists(dirReal)) {
      store.mkdir(dirReal);
    }
    const target: string = store.uniquePath(dirReal, item.name);
    const ok: boolean = copy ? store.copy(store.real(item.path), target) : store.move(store.real(item.path), target);
    this.detailPath = '';
    this.refreshList();
    promptAction.showToast({ message: ok ? (copy ? '已复制' : '已移动') : '操作失败', duration: 1500 });
  }

  private async doMkdir(name: string): Promise<void> {
    const store: FsStore | null = this.store;
    const vm: FileListView | null = this.vm;
    if (store === null || vm === null || name.length === 0) {
      return;
    }
    const base: string = vm.path === '/' ? '' : vm.path;
    const ok: boolean = store.mkdir(store.real(`${base}/${name}`));
    this.refreshList();
    promptAction.showToast({ message: ok ? '已创建' : '创建失败', duration: 1500 });
  }

  // ------------------------------------------------------------------ builders

  @Builder
  tabItem(index: number, label: string) {
    Column() {
      Text(label)
        .fontSize(this.tab === index ? 7.5 : 7)
        .fontWeight(this.tab === index ? FontWeight.Bold : FontWeight.Normal)
        .fontColor(this.tab === index ? '#FFFFFF' : '#6B7280')
    }
    .width('20%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.switchTab(index);
    })
  }

  @Builder
  header() {
    Row() {
      if (this.tab === 0 && this.filter.length > 0) {
        Text('‹')
          .fontSize(24)
          .fontColor('#93C5FD')
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130')
          .borderRadius(20)
          .onClick(async () => {
            const vm: FileListView | null = this.vm;
            if (vm !== null) {
              await vm.backToBuckets();
              this.title = '分类';
            }
          })
      } else if (this.tab === 1 && this.canGoUp) {
        Text('‹')
          .fontSize(24)
          .fontColor('#93C5FD')
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130')
          .borderRadius(20)
          .onClick(async () => {
            const vm: FileListView | null = this.vm;
            if (vm !== null) {
              await vm.up();
              this.title = vm.path;
            }
          })
      } else {
        Text('')
          .fontSize(10)
          .width(18)
      }
      if (this.selecting) {
        Text(`已选 ${this.selectedPaths.length}`)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FDE68A')
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .maxLines(1)
      } else {
        Text(shortName(this.title, 12))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor('#E5E7EB')
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .maxLines(1)
      }
      if (this.selecting) {
        Text('删除')
          .fontSize(11)
          .fontColor('#FCA5A5')
          .width(32)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.confirmDeleteSelected();
          })
        Text('取消')
          .fontSize(11)
          .fontColor('#93C5FD')
          .width(32)
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.cancelSelecting();
          })
      } else {
        if (this.canGoUp || this.filter.length > 0) {
          Text(this.gridMode ? '☰' : '▦')
            .fontSize(13)
            .fontColor('#93C5FD')
            .width(22)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.gridMode = !this.gridMode;
            })
        }
        if (this.tab === 1) {
          Text('+')
            .fontSize(13)
            .fontColor('#93C5FD')
            .width(22)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.inputMode = 'mkdir';
              this.inputValue = '';
              this.inputTarget = '';
            })
        } else {
          Text(this.vm === null ? '' : this.vm.sortLabel())
            .fontSize(9)
            .fontColor('#93C5FD')
            .width(30)
            .textAlign(TextAlign.End)
            .onClick(() => {
              const vm: FileListView | null = this.vm;
              if (vm !== null) {
                vm.cycleSort();
              }
            })
        }
      }
    }
    .width('100%')
    .height(HEADER_VP)
    .padding({ left: SIDE_PAD_VP, right: SIDE_PAD_VP })
  }

  @Builder
  filesPane() {
    Column() {
      this.header()
      // ArcList is the wearable container the official MusicHome sample uses; it
      // is wrapped so its arc drawing is clipped to the area above the tab bar.
      Column() {
        if (this.tab === 0 && this.filter.length === 0) {
          ArcList() {
            ForEach(this.buckets, (stat: BucketStat) => {
              ArcListItem() {
                this.pillRow(bucketIcon(stat.name), stat.name,
                  `${stat.count} 项 · ${fmtSize(stat.bytes)}`, () => {
                    this.openBucketAt(stat.name);
                  }, () => {
                  })
              }
              .width('90%')
            }, (stat: BucketStat) => stat.name)
          }
          .width('100%')
          .height('100%')
          .space(LengthMetrics.vp(8))
          .scrollBar(BarState.Off)
          .focusable(true)
          .focusOnTouch(true)
          .defaultFocus(true)
          .padding({ left: 4, right: 4 })
          .onDigitalCrown((event: CrownEvent) => {
            this.crownHaptic(event);
          })
        } else if (this.gridMode) {
          this.gridPane()
        } else {
          ArcList() {
            ForEach(this.items, (item: FileItem) => {
              ArcListItem() {
                this.itemRow(item)
              }
              .width('90%')
              .swipeAction({ end: this.rowActions(item) })
              .transition(TransitionEffect.OPACITY)
            }, (item: FileItem) => item.path)
          }
          .width('100%')
          .height('100%')
          .space(LengthMetrics.vp(8))
          .scrollBar(BarState.Off)
          .focusable(true)
          .focusOnTouch(true)
          .defaultFocus(true)
          .padding({ left: 4, right: 4 })
          .onDigitalCrown((event: CrownEvent) => {
            this.crownHaptic(event);
          })
        }
      }
      .width('100%')
      .layoutWeight(1)
      .clip(true)
      if (this.note.length > 0) {
        Text(this.note)
          .fontSize(9)
          .fontColor('#FCA5A5')
          .maxLines(1)
          .padding({ bottom: 2 })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  /** Thumbnail wall for a folder: three columns, tap to open. */
  @Builder
  gridPane() {
    Grid() {
      LazyForEach(this.fileSource, (item: FileItem) => {
        GridItem() {
          Column({ space: 3 }) {
            if (!item.isDir && item.kind === MediaKind.IMAGE) {
              Thumb({
                realPath: this.store === null ? '' : this.store.real(item.path),
                isImage: true,
                icon: iconOf(item),
                thumbSize: 40
              })
            } else {
              Text(iconOf(item))
                .fontSize(24)
            }
            Text(item.isDir ? '目录' :
              (extensionOf(item.name).length > 0 ? extensionOf(item.name).toUpperCase() : '文件'))
              .fontSize(8)
              .fontColor('#999999')
              .maxLines(1)
          }
          .width('100%')
          .height(56)
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#1B1F27')
          .borderRadius(10)
          .onClick(() => {
            if (this.selecting) {
              this.toggleSelect(item.path);
            } else {
              this.onRowTap(item);
            }
          })
          .gesture(
            LongPressGesture({ repeat: false })
              .onAction(() => {
                if (this.selecting) {
                  this.cancelSelecting();
                } else {
                  this.startSelecting(item.path);
                }
              })
          )
          .borderWidth(this.selecting && this.isSelected(item.path) ? 2 : 0)
          .borderColor('#4ADE80')
        }
      }, (item: FileItem) => item.path)
    }
    .columnsTemplate('1fr 1fr 1fr')
    .columnsGap(5)
    .rowsGap(5)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
    .height('100%')
    // The round display narrows above and below the centre line; 20 vp of side
    // padding keeps every tile inside the visible circle.
    .padding({ left: 20, right: 20, top: 4, bottom: 10 })
    .clip(true)
    .scrollBar(BarState.Off)
  }
  /** File row: real thumbnail when there is one, plus an always legible type. */
  @Builder
  itemRow(item: FileItem) {
    Row({ space: 10 }) {
      if (!item.isDir && item.kind === MediaKind.IMAGE) {
        Thumb({
          realPath: this.store === null ? '' : this.store.real(item.path),
          isImage: true,
          icon: iconOf(item),
          thumbSize: 36
        })
      } else {
        Text(iconOf(item))
          .fontSize(20)
          .width(36)
          .textAlign(TextAlign.Center)
      }
      Column({ space: 2 }) {
        Text(elideMiddle(item.name, 24))
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Start)
        // The type stays readable even when the name is truncated: the meta
        // line leads with the extension instead of hiding it at the end of a
        // clipped name.
        Text(item.isDir ? '目录' : `${extensionOf(item.name).toUpperCase()} · ${fmtSize(item.size)}`)
          .fontSize(14)
          .fontColor('#999999')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      // A selection marker on the right, so the row says whether it is included.
      if (this.selecting) {
        Text(this.isSelected(item.path) ? '✓' : '○')
          .fontSize(16)
          .fontColor(this.isSelected(item.path) ? '#4ADE80' : '#4B5563')
          .width(22)
          .textAlign(TextAlign.Center)
      }
    }
    .padding({ top: 10, bottom: 10, left: 12, right: 12 })
    .backgroundColor(this.selecting && this.isSelected(item.path) ? '#2F3A2F' : '#262626')
    .borderRadius('100%')
    .onClick(() => {
      if (this.selecting) {
        this.toggleSelect(item.path);
      } else {
        this.onRowTap(item);
      }
    })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => {
          if (this.selecting) {
            this.cancelSelecting();
          } else {
            this.startSelecting(item.path);
          }
        })
    )
  }
  /** Swipe-out actions: rename and delete, the two operations the sheet also offers. */
  @Builder
  rowActions(item: FileItem) {
    Row({ space: 4 }) {
      Text('改名')
        .fontSize(12)
        .fontColor('#FFFFFF')
        .width(46)
        .height(40)
        .textAlign(TextAlign.Center)
        .backgroundColor('#1D4ED8')
        .borderRadius(20)
        .onClick(() => {
          this.inputMode = 'rename';
          this.inputValue = item.name;
          this.inputTarget = item.path;
        })
      Text('更多')
        .fontSize(12)
        .fontColor('#FFFFFF')
        .width(46)
        .height(40)
        .textAlign(TextAlign.Center)
        .backgroundColor('#374151')
        .borderRadius(20)
        .onClick(() => {
          this.detailPath = item.path;
        })
      Text('删除')
        .fontSize(12)
        .fontColor('#FFFFFF')
        .width(46)
        .height(40)
        .textAlign(TextAlign.Center)
        .backgroundColor('#B91C1C')
        .borderRadius(20)
        .onClick(() => {
          this.confirmDelete(item);
        })
    }
    .padding({ left: 6 })
  }
  /** One capsule row, styled after the official watch song list. */
  @Builder
  pillRow(icon: string, name: string, meta: string, onTap: () => void, onHold: () => void) {
    Row({ space: 10 }) {
      Text(icon)
        .fontSize(20)
        .width(26)
        .textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(name)
          .fontSize(16)
          .maxFontScale(1.3)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Start)
        Text(meta)
          .fontSize(14)
          .maxFontScale(1.3)
          .fontColor('#999999')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .padding({ top: 10, bottom: 10, left: 12, right: 12 })
    .backgroundColor('#262626')
    .borderRadius('100%')
    .onClick(() => {
      onTap();
    })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => {
          onHold();
        })
    )
  }
  @Builder
  transportPane() {
    Column({ space: 3 }) {
      Text(this.running ? '服务运行中' : '服务已停止')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.running ? '#4ADE80' : '#9CA3AF')
      Text(this.addrText())
        .fontSize(12)
        .fontColor('#FFFFFF')
      // Full URLs, so nothing has to be assembled in the user's head.
      Text(this.httpPort > 0 ? `http://${this.ip}:${this.httpPort}` : '网页未启动')
        .fontSize(9)
        .fontColor('#FDE68A')
      Text(this.httpPort > 0 ? `访问码 ${this.httpCode}` : ' ')
        .fontSize(9)
        .fontColor('#FDE68A')
      Button(this.running ? '停止' : '启动')
        .width('56%')
        .height(26)
        .fontSize(11)
        .backgroundColor(this.running ? '#B91C1C' : '#1D4ED8')
        .enabled(!this.busy)
        .onClick(() => {
          this.toggleServer();
        })
      Text(this.clients > 0 ? `连接 ${this.clients}` : '手机连上面地址')
        .fontSize(8)
        .fontColor('#9CA3AF')
      // Everything that is a setting (FTP, keep-alive, logs) lives on its own
      // page: this one is only the state of the transfer service.
      Text('设置 ›')
        .fontSize(9)
        .fontColor('#93C5FD')
        .margin({ top: 2 })
        .onClick(() => {
          this.switchTab(4);
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 6, right: 6 })
  }

  @Builder
  settingsPane() {
    Column({ space: 4 }) {
      Text('设置')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
      // The watch only grants the audioPlayback continuous task, so a silent
      // loop is the one way to survive being backgrounded.
      Text(this.keepAlive ? '后台保活：开（静音播放）' : '后台保活：关')
        .fontSize(10)
        .fontColor(this.keepAlive ? '#4ADE80' : '#9CA3AF')
        .onClick(() => {
          this.toggleKeepAlive();
        })
      // FTP is plaintext and therefore opt-in; tapping asks for confirmation.
      Text(this.ftpRunning ? `FTP：开 ${this.ftpPort}` : 'FTP：关')
        .fontSize(10)
        .fontColor(this.ftpRunning ? '#FCA5A5' : '#9CA3AF')
        .onClick(() => {
          if (this.ftpRunning) {
            this.disableFtp();
          } else {
            this.confirmFtp();
          }
        })
      Text(`日志（${this.logLines.length}）`)
        .fontSize(9)
        .fontColor('#93C5FD')
        .margin({ top: 2 })
      Scroll() {
        Column({ space: 0 }) {
          ForEach(this.logLines, (line: string) => {
            Text(line)
              .fontSize(7)
              .fontColor('#6B7280')
              .maxLines(2)
              .width('100%')
          }, (line: string, index: number) => `${index}-${line}`)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .height(64)
      .width('100%')
      .scrollBar(BarState.Off)
      Text('清空日志')
        .fontSize(9)
        .fontColor('#FCA5A5')
        .onClick(() => {
          this.logLines = [];
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 8, right: 8 })
  }

  @Builder
  detailOverlay() {
    Column({ space: 5 }) {
      Text('文件操作')
        .fontSize(10)
        .fontColor('#9CA3AF')
      Text(shortName(this.detailPath.substring(this.detailPath.lastIndexOf('/') + 1), 16))
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor('#FFFFFF')
      Text(this.detailInfo())
        .fontSize(7)
        .fontColor('#93C5FD')
        .textAlign(TextAlign.Center)
      Row({ space: 6 }) {
        Text('重命名')
          .fontSize(9)
          .fontColor('#FFFFFF')
          .backgroundColor('#1D4ED8')
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            const item: FileItem | null = this.currentDetail();
            if (item !== null) {
              this.inputMode = 'rename';
              this.inputValue = item.name;
              this.inputTarget = item.path;
            }
          })
        Text('复制')
          .fontSize(9)
          .fontColor('#FFFFFF')
          .backgroundColor('#1F2937')
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            this.moveMode = 'copy';
          })
        Text('移动')
          .fontSize(9)
          .fontColor('#FFFFFF')
          .backgroundColor('#1F2937')
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            this.moveMode = 'move';
          })
      }
      Row({ space: 6 }) {
        Text('删除')
          .fontSize(9)
          .fontColor('#FFFFFF')
          .backgroundColor('#B91C1C')
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            const item: FileItem | null = this.currentDetail();
            if (item !== null) {
              this.confirmDelete(item);
            }
          })
        Text('关闭')
          .fontSize(9)
          .fontColor('#CBD5E1')
          .backgroundColor('#1F2937')
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 })
          .onClick(() => {
            this.detailPath = '';
          })
      }
    }
    .width(150)
    .padding(8)
    .backgroundColor('#151922')
    .borderRadius(12)
    .border({ width: 1, color: '#2B3444' })
  }

  private detailInfo(): string {
    const item: FileItem | null = this.currentDetail();
    if (item === null) {
      return '';
    }
    const kind: string = item.isDir ? '目录' : (item.kind === MediaKind.IMAGE ? '图片' :
      (item.kind === MediaKind.VIDEO ? '视频' : (item.kind === MediaKind.AUDIO ? '音频' :
        (item.kind === MediaKind.TEXT ? '文本' : '文件'))));
    return `${kind} · ${fmtSize(item.size)}${item.isDir ? '' : ' · ' + playLabel(item.playable)}`;
  }

  private confirmDelete(item: FileItem): void {
    AlertDialog.show({
      title: '删除',
      message: `${item.name}\n${fmtSize(item.size)}，此操作不可撤销`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: '#FCA5A5',
        action: () => {
          this.doDelete(item);
        }
      }
    });
  }

  @Builder
  inputOverlay() {
    Column({ space: 6 }) {
      Text(this.inputMode === 'mkdir' ? '新建文件夹' : '重命名')
        .fontSize(10)
        .fontColor('#9CA3AF')
      TextInput({ text: this.inputValue, placeholder: '名称' })
        .width('100%')
        .height(28)
        .fontSize(10)
        .backgroundColor('#0B0E14')
        .onChange((value: string) => {
          this.inputValue = value;
        })
      Row({ space: 8 }) {
        Text('取消')
          .fontSize(9)
          .fontColor('#CBD5E1')
          .backgroundColor('#1F2937')
          .borderRadius(6)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .onClick(() => {
            this.inputMode = '';
          })
        Text('确定')
          .fontSize(9)
          .fontColor('#FFFFFF')
          .backgroundColor('#1D4ED8')
          .borderRadius(6)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .onClick(async () => {
            const name: string = this.inputValue.trim();
            const mode: string = this.inputMode;
            const target: string = this.inputTarget;
            this.inputMode = '';
            if (name.length === 0) {
              return;
            }
            if (mode === 'mkdir') {
              await this.doMkdir(name);
            } else {
              const item: FileItem | null = this.currentDetail();
              if (item !== null && item.path === target) {
                await this.doRename(item, name);
              }
            }
          })
      }
    }
    .width(150)
    .padding(8)
    .backgroundColor('#151922')
    .borderRadius(12)
    .border({ width: 1, color: '#2B3444' })
  }

  @Builder
  moveOverlay() {
    Column({ space: 4 }) {
      Text(this.moveMode === 'copy' ? '复制到分类' : '移动到分类')
        .fontSize(10)
        .fontColor('#9CA3AF')
      ForEach(BUCKETS, (name: string) => {
        Row() {
          Text(bucketIcon(name))
            .fontSize(10)
            .width(18)
          Text(name)
            .fontSize(9)
            .fontColor('#E5E7EB')
            .layoutWeight(1)
        }
        .width('100%')
        .height(22)
        .padding({ left: 6, right: 6 })
        .onClick(async () => {
          const item: FileItem | null = this.currentDetail();
          const mode: string = this.moveMode;
          this.moveMode = '';
          if (item !== null) {
            await this.doCopyMove(item, name, mode === 'copy');
          }
        })
      }, (name: string) => name)
      Text('取消')
        .fontSize(9)
        .fontColor('#CBD5E1')
        .onClick(() => {
          this.moveMode = '';
        })
    }
    .width(150)
    .padding(8)
    .backgroundColor('#151922')
    .borderRadius(12)
    .border({ width: 1, color: '#2B3444' })
  }

  build() {
    Stack() {
      Column() {
        if (this.tab === 3) {
          this.transportPane()
        } else if (this.tab === 4) {
          this.settingsPane()
        } else {
          this.filesPane()
        }
        Row() {
          this.tabItem(0, '分类')
          this.tabItem(1, '目录')
          this.tabItem(2, '最近')
          this.tabItem(3, '服务')
          this.tabItem(4, '设置')
        }
        .width(176)
        .height(TAB_VP)
        .backgroundColor('#151922')
        .borderRadius(TAB_VP / 2)
      }
      .width('100%')
      .height('100%')
      // Everything except the full-screen viewer/overlays lives inside the
      // inscribed circle; the padding is on this Column, not on the Stack.
      .padding({ top: TOP_PAD_VP, bottom: BOTTOM_PAD_VP })
      .focusable(true)
      .defaultFocus(true)
      .focusOnTouch(true)
      .id('home-root')

      if (this.screen === 'image') {
        ImageViewer({
          realPath: this.openReal,
          name: this.openName,
          fileSize: this.openSize,
          ordinal: this.imageIndex + 1,
          total: this.imageList.length,
          prevReal: this.neighborReal(-1),
          nextReal: this.neighborReal(1),
          onClose: () => {
            this.closeScreen();
          },
          onPrev: () => {
            this.stepImage(-1);
          },
          onNext: () => {
            this.stepImage(1);
          }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })))
      }

      if (this.screen === 'video') {
        VideoViewer({
          realPath: this.openReal,
          name: this.openName,
          fileSize: this.openSize,
          ordinal: this.videoIndex + 1,
          total: this.videoList.length,
          onClose: () => {
            this.closeScreen();
          },
          onPrev: () => {
            this.stepVideo(-1);
          },
          onNext: () => {
            this.stepVideo(1);
          }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })))
      }

      if (this.screen === 'audio') {
        AudioViewer({
          realPath: this.openReal,
          name: this.openName,
          fileSize: this.openSize,
          ordinal: this.audioIndex + 1,
          total: this.audioList.length,
          modeLabel: this.modeLabel(),
          playMode: this.playMode,
          trackNames: this.audioNames(),
          currentIndex: this.audioIndex,
          onSelectTrack: (index: number) => {
            this.queue.select(index);
            this.audioIndex = this.queue.currentIndex();
            this.openCurrentAudio();
          },
          onCycleMode: () => {
            this.cycleMode();
          },
          onClose: () => {
            this.closeScreen();
          },
          onPrev: () => {
            this.stepAudio(-1);
          },
          onNext: () => {
            this.stepAudio(1, true);
          }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })))
      }

      if (this.screen === 'text') {
        TextReader({
          realPath: this.openReal,
          name: this.openName,
          fileSize: this.openSize,
          onClose: () => {
            this.closeScreen();
          }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.98, y: 0.98 })))
      }

      if (this.detailPath.length > 0) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000080')
          .onClick(() => {
            this.detailPath = '';
          })
        this.detailOverlay()
      }

      if (this.inputMode.length > 0) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000080')
        this.inputOverlay()
      }

      if (this.moveMode.length > 0) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000080')
        this.moveOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0F1115')
  }
}

/** Placeholder source for the first frame, before the view model exists. */
class FileDataPlaceholder implements IDataSource {
  totalCount(): number {
    return 0;
  }

  getData(index: number): FileItem {
    return new FileItem();
  }

  registerDataChangeListener(listener: DataChangeListener): void {
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
  }
}




























































































