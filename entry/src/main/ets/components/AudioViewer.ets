import { common } from '@kit.AbilityKit';
import { acquireScreen, releaseScreen } from '../services/ScreenKeeper';
import { AudioPlayer, fmtClock } from '../services/AudioPlayer';

/**
 * Audio player screen.
 *
 * The page content stays inside the inscribed square; the back button lives in
 * the top ear so it never eats a row. Transport is previous / play-pause / next,
 * and the volume row has explicit - / + buttons because a bare slider is hard
 * to hit on a 233 vp circle.
 */
@Component
export struct AudioViewer {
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
  @State volume: number = 0.8;
  @State error: string = '';
  private player: AudioPlayer = new AudioPlayer();
  private crownAccum: number = 0;
  private crownLockUntil: number = 0;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    acquireScreen(ctx);
    this.player.onState = (state: string) => {
      this.state = state;
      if (state === 'prepared' || state === 'playing') {
        this.player.setVolume(this.volume);
      }
    };
    this.player.onTime = (position: number, duration: number) => {
      this.positionMs = position;
      this.durationMs = duration;
    };
    this.player.onError = (message: string) => {
      this.error = `无法播放 (${message})`;
      this.state = 'error';
    };
    this.player.onComplete = () => {
      this.onNext();
    };
    this.open();
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus('audio-root');
      } catch (e) {
      }
    }, 200);
  }

  aboutToDisappear(): void {
    this.player.release();
    releaseScreen();
  }

  onPathChanged(): void {
    this.positionMs = 0;
    this.durationMs = 0;
    this.error = '';
    this.open();
  }

  private open(): void {
    if (this.realPath.length === 0) {
      return;
    }
    this.player.open(this.realPath, this.fileSize);
  }

  private pct(): number {
    if (this.durationMs <= 0) {
      return 0;
    }
    return Math.min(100, Math.max(0, (this.positionMs * 100) / this.durationMs));
  }

  private changeVolume(delta: number): void {
    const next: number = Math.min(1, Math.max(0, Math.round((this.volume + delta) * 10) / 10));
    if (next === this.volume) {
      return;
    }
    this.volume = next;
    this.player.setVolume(next);
  }

  private onCrown(event: CrownEvent): void {
    if (Date.now() < this.crownLockUntil) {
      return;
    }
    this.crownAccum += event.degree;
    if (this.crownAccum > 12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 200;
      this.player.seekMs(this.positionMs + 10000);
    } else if (this.crownAccum < -12) {
      this.crownAccum = 0;
      this.crownLockUntil = Date.now() + 200;
      this.player.seekMs(this.positionMs - 10000);
    }
  }

  @Builder
  roundButton(label: string, size: number, fontSize: number, bg: string, fg: string, action: () => void) {
    Text(label)
      .fontSize(fontSize)
      .fontColor(fg)
      .width(size)
      .height(size)
      .textAlign(TextAlign.Center)
      .backgroundColor(bg)
      .borderRadius(size / 2)
      .onClick(() => {
        action();
      })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // --- content: the inscribed square ---
      Column({ space: 3 }) {
        Text('🎵')
          .fontSize(26)
        Text(this.state === 'playing' ? '播放中' : (this.state === 'paused' ? '已暂停' :
          (this.state === 'completed' ? '已结束' : (this.state === 'error' ? '无法播放' : '准备中'))))
          .fontSize(11)
          .fontColor('#4ADE80')
        Text(this.name)
          .fontSize(9)
          .fontColor('#9CA3AF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Center)

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(5)
            .backgroundColor('#1F2937')
            .borderRadius(3)
          Row()
            .width(`${this.pct()}%`)
            .height(5)
            .backgroundColor('#4ADE80')
            .borderRadius(3)
        }
        .width('82%')
        .height(5)

        Text(`${fmtClock(this.positionMs)} / ${fmtClock(this.durationMs)}`)
          .fontSize(10)
          .fontColor('#CBD5E1')

        Row({ space: 10 }) {
          this.roundButton('⏮', 32, 14, '#1B2130', '#E5E7EB', () => {
            this.onPrev();
          })
          this.roundButton(this.state === 'playing' ? '⏸' : '▶', 40, 16, '#4ADE80', '#0B0E14', () => {
            this.player.toggle();
          })
          this.roundButton('⏭', 32, 14, '#1B2130', '#E5E7EB', () => {
            this.onNext();
          })
        }
        .margin({ top: 2 })

        // --- volume: explicit - / + around a bar that also accepts a tap ---
        Row({ space: 6 }) {
          this.roundButton('−', 28, 14, '#1B2130', '#93C5FD', () => {
            this.changeVolume(-0.1);
          })
          Stack({ alignContent: Alignment.Start }) {
            Row()
              .width('100%')
              .height(5)
              .backgroundColor('#1F2937')
              .borderRadius(3)
            Row()
              .width(`${Math.round(this.volume * 100)}%`)
              .height(5)
              .backgroundColor('#FDE68A')
              .borderRadius(3)
          }
          .width(78)
          .height(5)
          .onClick((event: ClickEvent) => {
            const ratio: number = Math.min(1, Math.max(0, event.x / 78));
            this.volume = Math.round(ratio * 10) / 10;
            this.player.setVolume(this.volume);
          })
          this.roundButton('+', 28, 14, '#1B2130', '#93C5FD', () => {
            this.changeVolume(0.1);
          })
        }
        .margin({ top: 2 })

        // The state line already says 无法播放; the raw code goes to hilog,
        // not into the page, where it collided with the counter in the bottom ear.
      }
      .width(165)
      .height(165)
      .padding({ top: 14 })
      .justifyContent(FlexAlign.Center)

      // --- ears: back on top, track counter at the bottom ---
      Column() {
        this.roundButton('‹', 40, 24, '#1B2130', '#FFFFFF', () => {
          this.onClose();
        })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.Center)
      .padding({ top: 6 })
      .hitTestBehavior(HitTestMode.Transparent)

      Column() {
        Text(`${this.ordinal}/${this.total}`)
          .fontSize(10)
          .fontColor('#93C5FD')
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .alignItems(HorizontalAlign.Center)
      .padding({ bottom: 8 })
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0B0E14')
    .id('audio-root')
    .focusable(true)
    .defaultFocus(true)
    .focusOnTouch(true)
    .onDigitalCrown((event: CrownEvent) => {
      this.onCrown(event);
    })
  }
}


