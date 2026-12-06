import { hilog } from '@kit.PerformanceAnalysisKit';
import { HttpServer, HttpStatus } from './HttpServer';
import { FtpServer, FtpStatus } from './FtpServer';
import { FsStore } from './FsStore';
import { inspect, MediaInfo, MediaKind, Playability } from './Metadata';
import { imageInfo, ImageMeta } from './MediaBackend';

/** Everything the UI needs to render, in one snapshot. */
export class ServerStatus {
  running: boolean = false;
  ip: string = '';
  root: string = '';
  ftpRunning: boolean = false;
  ftpPort: number = 0;
  ftpUser: string = '';
  ftpPass: string = '';
  httpPort: number = 0;
  httpCode: string = '';
}

/**
 * Owns the transport layer. The UI starts and stops one thing and renders one
 * snapshot; it does not know that there are two servers, nor how either works.
 */
export class ServerHub {
  private http: HttpServer = new HttpServer();
  private ftp: FtpServer = new FtpServer();
  private store: FsStore = new FsStore('');
  private ip: string = '';
  private root: string = '';
  private startupProbe: string = '';

  onStatus: (st: ServerStatus) => void = (st: ServerStatus) => {
  };
  onLog: (line: string) => void = (line: string) => {
  };

  constructor() {
    this.http.onLog = (msg: string) => this.onLog(msg);
    this.ftp.onLog = (msg: string) => this.onLog(msg);
    this.ftp.onStatus = (st: FtpStatus) => this.emit();
    this.http.onEncUsed = () => {
      if (this.ftp.isRunning()) {
        this.stopFtp();
        this.onLog('加密模式启用，已自动停止 FTP');
      }
    };
    this.http.onStatus = (st: HttpStatus) => this.emit();
  }

  isRunning(): boolean {
    return this.http.isRunning() || this.ftp.isRunning();
  }

  status(): ServerStatus {
    const st: ServerStatus = new ServerStatus();
    st.running = this.isRunning();
    st.ip = this.ip;
    st.root = this.root;
    st.ftpRunning = this.ftp.isRunning();
    st.ftpPort = this.ftp.currentPort();
    st.ftpUser = this.ftp.status().user;
    st.ftpPass = this.ftp.status().pass;
    st.httpPort = this.http.status().port;
    st.httpCode = this.http.status().code;
    return st;
  }

  /** Result of the one-off sample inspection done at start, for diagnostics. */
  probeLine(): string {
    return this.startupProbe;
  }

  async start(root: string, ip: string, encBundle: string, encClient: string,
    preferredPort: number = 0): Promise<void> {
    this.root = root;
    this.ip = ip;
    this.store = new FsStore(root);
    this.store.ensureRoot();
    const swept: number = this.store.sweepTemp(60 * 60 * 1000);
    if (swept > 0) {
      this.onLog(`cleaned ${swept} stale upload temp file(s)`);
    }
    try {
      await this.http.start(root, ip, encBundle, encClient, preferredPort);
    } catch (e) {
      this.onLog(`HTTP start failed: ${(e as Error).message}`);
    }
    this.startupProbe = await this.inspectSample();
    this.emit();
  }

  /** FTP is opt-in: nothing in start() touches it. */
  async startFtp(): Promise<FtpStatus> {
    const st: FtpStatus = await this.ftp.start(this.root, this.ip);
    this.emit();
    return st;
  }

  async stopFtp(): Promise<void> {
    await this.ftp.stop();
    this.emit();
  }

  async stop(): Promise<void> {
    await this.ftp.stop();
    await this.http.stop();
    this.emit();
  }

  /**
   * Stage 1 self-check: run the metadata layer over one real file in each
   * bucket and log the verdict. This is what proves the layer works on the
   * device without needing a UI page yet.
   */
  private async inspectSample(): Promise<string> {
    const buckets: string[] = ['Images', 'Videos', 'Audio', 'Documents'];
    let line: string = '';
    for (let i = 0; i < buckets.length; i++) {
      const dirReal: string = this.store.real(`/${buckets[i]}`);
      const entries = this.store.list(dirReal);
      if (entries.length === 0) {
        continue;
      }
      const first = entries[0];
      const real: string = `${dirReal}/${first.name}`;
      const info: MediaInfo = inspect(first.name, first.size, (count: number) => {
        return this.store.readHead(real, count);
      });
      line += `[${buckets[i]}] ${first.name} ${info.mime} kind=${MediaKind[info.kind]} `;
      line += `container=${info.container} codec=${info.codec} play=${Playability[info.policyPlayable]}`;
      if (info.kind === MediaKind.IMAGE) {
        const meta: ImageMeta = await imageInfo(real);
        line += meta.ok ? ` size=${meta.width}x${meta.height}` : ` size=ERR(${meta.error})`;
      }
      hilog.info(0x0100, 'WatchProbe', '%{public}s', line);
      line += '\n';
      break;
    }
    if (line.length === 0) {
      hilog.info(0x0100, 'WatchProbe', '%{public}s', 'no sample files in buckets yet');
      return 'no sample';
    }
    return line.trim();
  }

  private emit(): void {
    this.onStatus(this.status());
  }
}







