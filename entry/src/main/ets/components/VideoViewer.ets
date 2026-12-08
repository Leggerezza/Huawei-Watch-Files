import { common } from '@kit.AbilityKit';
import { acquireScreen, releaseScreen } from '../services/ScreenKeeper';
import { VideoPlayer, clockText } from '../services/VideoPlayer';
import { elideMiddle } from '../services/Elide';

/**
 * Video screen.
 *
 * The picture sits in the inscribed square; chrome goes to the ears: back on
 * top, prev/next on the sides, progress and clock at the bottom. A tap on the
 * picture toggles play/pause, the crown seeks +/-10 s.
 */
@Component
export struct VideoViewer {
  @Prop @Watch('onPathChanged') realPath: string;
  @Prop name: string;
  @Prop fileSize: number;
  @Prop ordinal: number;
  @Prop total: number;
  onClose: () => void = () => {
  };
  onPrev: () => void = () => {
  };
  onNext: () => void = () => {
  };

  @State state: string = 'idle';
  @State positionMs: number = 0;
  @State durationMs: number = 0;
  @State videoW: number = 320;
  @State videoH: number = 240;
  @State error: string = '';
  private player: VideoPlayer = new VideoPlayer();
  private controller: XComponentController = new XComponentController();
  private crownAccum: number = 0;
  private crownLockUntil: number = 0;
  private surfaceId: string = '';

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    acquireScreen(ctx);
    this.player.onState = (state: string) => {
      this.state = state;
    };
    this.player.onTime = (position: number, duration: number) => {
      this.positionMs = position;
      this.durationMs = duration;
    };
    this.player.onSize = (width: number, height: number) => {
      if (width > 0 && height > 0) {
        this.videoW = width;
        this.videoH = height;
      }
    };
    this.player.onError = (message: string) => {
      // 5400106 means the demuxer refused the container, which is the whole
      // story a user needs: this device cannot open this file.
      this.error = message === '5400106' ? '设备不支持该容器的视频' : `无法播放 (${message})`;
    };
    this.player.onComplete = () => {
      this.onNext();
    };
  }

  aboutToDisappear(): void {
    this.player.release();
    releaseScreen();
  }

  onPathChanged(): void {
    this.positionMs = 0;
    this.durationMs = 0;
    this.error = '';
    if (this.surfaceId.length > 0) {
      this.player.open(this.realPath, this.fileSize, this.surfaceId);
    }
  }

  /** Picture box inside the 150 vp square, keeping the source aspect. */
  private pictureWidth(): number {
    const max: number = 150;
    if (this.videoW >= this.videoH) {
      return max;
    }
    return Math.max(40, (max * this.videoW) / this.videoH);
  }

  private pictureHeight(): number {
    const max: number = 150;
    if (this.videoH >= this.videoW) {
      return max;
    }
    return Math.max(40, (max * this.videoH) / this.videoW);
  }

  private pct(): number {
    if (this.durationMs <= 0) {
      return 0;
    }
    return Math.min(100, Math.max(0, (this.positionMs * 100) / this.durationMs));
  }

  private onCrown(event: CrownEvent): void {
    if (Date.now() < this.crownLockUntil) {
      return;
    }
    this.crownAccum += event.degree;
    if (this.crownAccum > 12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 220;
      this.player.seekMs(this.positionMs + 10000);
    } else if (this.crownAccum < -12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 220;
      this.player.seekMs(this.positionMs - 10000);
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        XComponent({
          id: 'video-surface',
          type: XComponentType.SURFACE,
          controller: this.controller
        })
          .width(this.pictureWidth())
          .height(this.pictureHeight())
          .backgroundColor('#000000')
          .onLoad(() => {
            try {
              this.surfaceId = this.controller.getXComponentSurfaceId();
            } catch (e) {
              this.error = '无法创建视频表面';
              return;
            }
            this.player.open(this.realPath, this.fileSize, this.surfaceId);
          })
          .onClick(() => {
            this.player.toggle();
          })
      }
      .width(150)
      .height(150)
      .justifyContent(FlexAlign.Center)

      if (this.error.length > 0) {
        Text(this.error)
          .fontSize(9)
          .fontColor('#FCA5A5')
          .textAlign(TextAlign.Center)
          .width(140)
      }

      // top ear: back, and which clip is playing
      Column({ space: 2 }) {
        Text('‹')
          .fontSize(24)
          .fontColor('#FFFFFF')
          .width(40)
          .height(40)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130')
          .borderRadius(20)
          .onClick(() => {
            this.onClose();
          })
        Text(elideMiddle(this.name, 18))
          .fontSize(8)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .width(150)
          .textAlign(TextAlign.Center)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 4 })
      .hitTestBehavior(HitTestMode.Transparent)

      // side ears: prev / next
      Row() {
        Text('‹')
          .fontSize(18)
          .fontColor('#FFFFFF')
          .width(32)
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130CC')
          .borderRadius(16)
          .onClick(() => {
            this.onPrev();
          })
        Text('›')
          .fontSize(18)
          .fontColor('#FFFFFF')
          .width(32)
          .height(32)
          .textAlign(TextAlign.Center)
          .backgroundColor('#1B2130CC')
          .borderRadius(16)
          .onClick(() => {
            this.onNext();
          })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.SpaceBetween)
      .alignItems(VerticalAlign.Center)
      .padding({ left: 2, right: 2 })
      .hitTestBehavior(HitTestMode.Transparent)

      // bottom ear: progress, clock, counter
      Column({ space: 2 }) {
        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(4)
            .backgroundColor('#1F2937')
            .borderRadius(2)
          Row()
            .width(`${this.pct()}%`)
            .height(4)
            .backgroundColor('#4ADE80')
            .borderRadius(2)
        }
        .width(110)
        .height(4)
        Text(`${clockText(this.positionMs)} / ${clockText(this.durationMs)}  ${this.ordinal}/${this.total}`)
          .fontSize(9)
          .fontColor('#93C5FD')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .padding({ bottom: 6 })
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
    .onDigitalCrown((event: CrownEvent) => {
      this.onCrown(event);
    })
  }
}




