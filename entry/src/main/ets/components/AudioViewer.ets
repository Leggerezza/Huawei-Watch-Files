import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { acquireScreen, releaseScreen } from '../services/ScreenKeeper';
import { AudioPlayer, fmtClock } from '../services/AudioPlayer';
import { Lyrics, LyricLine, loadLyrics } from '../services/Lrc';
import { TrackMeta, readTrackMeta } from '../services/TrackMeta';
import { AvSessionBridge } from '../services/AvSessionBridge';
import { audio } from '@kit.AudioKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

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
  @Prop modeLabel: string;
  @Prop @Watch('onPlayModeChanged') playMode: number;
  @Prop trackNames: string[];
  @Prop currentIndex: number;
  onSelectTrack: (index: number) => void = () => {
  };
  onCycleMode: () => void = () => {
  };
  onClose: () => void = () => {
  };
  onPrev: () => void = () => {
  };
  onNext: () => void = () => {
  };

  @State state: string = 'idle';
  @State meta: TrackMeta = new TrackMeta();
  @State positionMs: number = 0;
  private lastPaint: number = 0;
  private lastSessionAt: number = 0;
  @State durationMs: number = 0;
  @State volume: number = 0.8;
  @State error: string = '';
  /** system media volume, shown because a muted stream looks like a broken player */
  @State sysVolume: number = -1;
  /** Swipe right-to-left shows the lyric screen; it is a view, not a route. */
  @State showLyrics: boolean = false;
  @State lyrics: Lyrics = new Lyrics();
  /** Follow the playback line; turning it off lets the lyric list be browsed. */
  @State lyricsFollow: boolean = true;
  /** Secondary page: volume, sleep timer and playlist live here, not on the player. */
  @State showMenu: boolean = false;
  @State showQueue: boolean = false;
  @State sleepMinutes: number = 0;
  @State sleepLeft: number = 0;
  private lyricScroller: Scroller = new Scroller();
  private sleepTimer: number = -1;
  private lastLine: number = -1;
  private session: AvSessionBridge = new AvSessionBridge();
  /** Reset on every successful open; bounds the error auto-skip. */
  private skipGuard: number = 0;
  private player: AudioPlayer = new AudioPlayer();
  private crownAccum: number = 0;
  private bgTask: boolean = false;
  private crownLockUntil: number = 0;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    acquireScreen(ctx);
    this.session.onPlay = () => {
      this.player.toggle();
    };
    this.session.onPause = () => {
      this.player.toggle();
    };
    this.session.onNext = () => {
      this.onNext();
    };
    this.session.onPrev = () => {
      this.onPrev();
    };
    this.session.onSeek = (ms: number) => {
      this.player.seekMs(ms);
    };
    this.session.init(ctx);
    // Lyrics are paired by name with the track, independently of how they got
    // here: song.mp3 + song.lrc, uploaded in either order.
    this.lyrics = loadLyrics(this.realPath);
    // Tags and cover for the track the player was opened with. loadMeta used to
    // run only from the realPath watcher, which fires on a switch but not on the
    // first render, so the first track of a session had no title, no artist, no
    // artwork - and the watch's media card had no metadata either.
    this.loadMeta();
    this.player.onState = (state: string) => {
      this.state = state;
      if (state === 'prepared' || state === 'playing') {
        // A track that opened is proof the queue is healthy again.
        this.skipGuard = 0;
        this.player.setVolume(this.volume);
      }
      if (state === 'playing') {
        this.session.setPlaying(true);
        this.keepPlaying();
      } else if (state === 'paused' || state === 'completed' || state === 'error') {
        this.session.setPlaying(false);
        this.stopKeeping();
      }
    };
    this.player.onTime = (position: number, duration: number) => {
      // AVPlayer reports about ten times a second. Repainting the whole
      // page and pushing a position into AVSession at that rate is both
      // wasteful and, on the watch, enough to stall playback when the
      // screen is off: the session IPC alone ran at ~10/s.
      const now: number = Date.now();
      this.durationMs = duration;
      if (Math.abs(position - this.positionMs) >= 250 || now - this.lastPaint >= 1000) {
        this.positionMs = position;
        this.lastPaint = now;
        this.followLyrics();
      }
      if (now - this.lastSessionAt >= 1000) {
        this.lastSessionAt = now;
        this.session.setPosition(position);
      }
    };
    this.player.onError = (message: string) => {
      this.error = `无法播放 (${message})`;
      this.state = 'error';
      // A file that cannot be decoded must not end the session: try the next
      // track once. The guard stops a folder of broken files from looping.
      if (this.skipGuard < 2) {
        this.skipGuard += 1;
        setTimeout(() => {
          this.onNext();
        }, 700);
      }
    };
    this.player.onComplete = () => {
      this.onNext();
    };
    this.open();
    this.readSystemVolume();
    setTimeout(() => {
      try {
        this.getUIContext().getFocusController().requestFocus('audio-root');
      } catch (e) {
      }
    }, 200);
  }

  aboutToDisappear(): void {
    // The sleep timer holds an interval that would otherwise outlive the page
    // and call toggle() on a released player one minute later.
    this.setSleepTimer(0);
    this.stopKeeping();
    this.player.release();
    this.session.release();
    releaseScreen();
  }

  /** Keeps audio alive when the screen goes off, now that the manifest declares
   * audioPlayback. Before that the request answered 9800005 bgMode is invalid. */
  private async keepPlaying(): Promise<void> {
    if (this.bgTask) {
      return;
    }
    hilog.info(0x0100, 'WatchAudio', 'keepPlaying: requesting continuous task');
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: ctx.abilityInfo.bundleName, abilityName: ctx.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent);
      this.bgTask = true;
      hilog.info(0x0100, 'WatchAudio', 'audioPlayback background task granted');
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchAudio', 'background task refused: %{public}s',
        err !== undefined && err.message !== undefined ? err.message : `${e}`);
    }
  }

  private async stopKeeping(): Promise<void> {
    hilog.info(0x0100, 'WatchAudio', 'stopKeeping called');
    if (!this.bgTask) {
      return;
    }
    this.bgTask = false;
    try {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await backgroundTaskManager.stopBackgroundRunning(ctx);
    } catch (e) {
    }
  }

  onPathChanged(): void {
    this.positionMs = 0;
    this.durationMs = 0;
    this.error = '';
    // Lyrics belong to the track, so they are re-resolved on every switch:
    // an .lrc that arrived later still pairs, and the previous track's lines
    // never linger on the screen.
    this.lyrics = loadLyrics(this.realPath);
    this.loadMeta();
    this.open();
    this.readSystemVolume();
  }

  /** Mode changes must reach the system transport controls too, not just the UI. */
  onPlayModeChanged(): void {
    this.session.setLoopMode(this.playMode);
  }
  /** Tags and cover for the current track, then the same data into the system session. */
  private async loadMeta(): Promise<void> {
    const path: string = this.realPath;
    const meta: TrackMeta = await readTrackMeta(path);
    if (path !== this.realPath) {
      return;
    }
    this.meta = meta;
    this.session.setTrack(meta, this.name, meta.durationMs);
    this.session.setLoopMode(this.playMode);
  }
  private async readSystemVolume(): Promise<void> {
    try {
      const manager: audio.AudioManager = audio.getAudioManager();
      const volumeManager: audio.AudioVolumeManager = manager.getVolumeManager();
      const group: audio.AudioVolumeGroupManager =
        await volumeManager.getVolumeGroupManager(audio.DEFAULT_VOLUME_GROUP_ID);
      const v: number = await group.getVolume(audio.AudioVolumeType.MEDIA);
      this.sysVolume = v;
      hilog.info(0x0100, 'WatchAudio', 'system media volume=%{public}s', `${v}`);
      if (v === 0) {
        this.error = '系统媒体音量为 0，请先调高音量';
      }
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchAudio', 'volume query failed: %{public}s',
        err !== undefined && err.message !== undefined ? err.message : `${e}`);
    }
  }

  private open(): void {
    if (this.realPath.length === 0) {
      return;
    }
    this.player.open(this.realPath, this.fileSize);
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

  /** The line being sung now, or a placeholder when there are no lyrics. */
  /** mm:ss left on the sleep timer. */
  private sleepText(): string {
    const s: number = Math.max(0, this.sleepLeft);
    const m: number = Math.floor(s / 60);
    const sec: number = s % 60;
    const padded: string = sec < 10 ? `0${sec}` : `${sec}`;
    return `${m}:${padded}`;
  }

  private currentLineIndex(): number {
    return this.lyrics.ok ? this.lyrics.indexAt(this.positionMs) : -1;
  }
  /** Keeps the highlighted line centred while playback runs. */
  private followLyrics(): void {
    if (!this.lyricsFollow || !this.lyrics.ok) {
      return;
    }
    const line: number = this.lyrics.indexAt(this.positionMs);
    if (line < 0 || line === this.lastLine) {
      return;
    }
    this.lastLine = line;
    try {
      this.lyricScroller.scrollToIndex(line, true, ScrollAlign.CENTER);
    } catch (e) {
    }
  }

  /** 0 cancels; otherwise stop playback after that many minutes. */
  private setSleepTimer(minutes: number): void {
    if (this.sleepTimer !== -1) {
      clearInterval(this.sleepTimer);
      this.sleepTimer = -1;
    }
    this.sleepMinutes = minutes;
    this.sleepLeft = minutes * 60;
    if (minutes === 0) {
      return;
    }
    this.sleepTimer = setInterval(() => {
      this.sleepLeft -= 1;
      if (this.sleepLeft <= 0) {
        clearInterval(this.sleepTimer);
        this.sleepTimer = -1;
        this.sleepMinutes = 0;
        this.sleepLeft = 0;
        this.player.toggle();
      }
    }, 1000);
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
      Column({ space: 2 }) {
        // Album art when the file or its folder ships one; a letter tile when it
        // does not. Never an empty image box.
        if (this.meta.cover !== null) {
          Image(this.meta.cover)
            .width(48)
            .height(48)
            .borderRadius(24)
            .objectFit(ImageFit.Cover)
        } else {
          Text(this.meta.initial())
            .fontSize(20)
            .fontColor('#FFFFFF')
            .width(48)
            .height(48)
            .borderRadius(24)
            .textAlign(TextAlign.Center)
            .backgroundColor('#262626')
        }
        Text(this.state === 'playing' ? '播放中' : (this.state === 'paused' ? '已暂停' :
          (this.state === 'completed' ? '已结束' : (this.state === 'error' ? '无法播放' : '准备中'))))
          .fontSize(14)
          .fontColor('#99FFFFFF')
        Text(this.meta.title.length > 0 ? this.meta.title : this.name)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.MARQUEE })
          .width('100%')
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.showMenu = true;
          })
        if (this.meta.artist.length > 0) {
          Text(this.meta.artist)
            .fontSize(12)
            .fontColor('#99FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Center)
        }

        // Official watch style: a Slider with a 1 vp transparent block, so the
        // bar reads as a thin line that is still easy to scrub.
        Slider({
          value: this.positionMs,
          min: 0,
          max: Math.max(1, this.durationMs),
          style: SliderStyle.OutSet
        })
          .blockColor('#00FFFFFF')
          .selectedColor('#DBFFFFFF')
          .trackColor('#33FFFFFF')
          .trackThickness(3)
          .width('94%')
          .height(14)
          .onChange((value: number, mode: SliderChangeMode) => {
            if (mode === SliderChangeMode.End) {
              this.player.seekMs(Math.round(value));
            }
          })
        Text(`${fmtClock(this.positionMs)} / ${fmtClock(this.durationMs)}`)
          .fontSize(12)
          .fontColor('#99FFFFFF')
        if (this.sleepMinutes > 0) {
          Text(`定时 ${this.sleepText()}`)
            .fontSize(9)
            .fontColor('#FDE68A')
        }

        if (this.sysVolume === 0) {
          Text('系统媒体音量为 0，请调高音量')
            .fontSize(8)
            .fontColor('#FDE68A')
            .maxLines(1)
        }

        Row({ space: 10 }) {
          this.roundButton('⏮', 32, 14, '#1B2130', '#E5E7EB', () => {
            this.onPrev();
          })
          // Inlined rather than passed to the builder: a computed label argument
          // did not re-evaluate, so the button kept saying 播放 while playing.
          Text(this.state === 'playing' ? '暂停' : '播放')
            .fontSize(11)
            .fontColor('#0B0E14')
            .width(40)
            .height(40)
            .textAlign(TextAlign.Center)
            .backgroundColor('#4ADE80')
            .borderRadius(20)
            .onClick(() => {
              this.player.toggle();
            })
          this.roundButton('⏭', 32, 14, '#1B2130', '#E5E7EB', () => {
            this.onNext();
          })
        }
        .margin({ top: 2 })


        // The state line already says 无法播放; the raw code goes to hilog,
        // not into the page, where it collided with the counter in the bottom ear.
      }
      .width(165)
      .height(165)
      .justifyContent(FlexAlign.Center)

      // --- lyric screen: same square, reached by swiping right-to-left ---
      if (this.showQueue) {
        Column({ space: 0 }) {
          Text('歌单')
            .fontSize(11)
            .fontColor('#93C5FD')
            .margin({ bottom: 2 })
          List() {
            ForEach(this.trackNames, (track: string, index: number) => {
              ListItem() {
                Text(track)
                  .fontSize(12)
                  .fontColor(index === this.currentIndex ? '#FFFFFF' : '#999999')
                  .fontWeight(index === this.currentIndex ? FontWeight.Bold : FontWeight.Normal)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
                  .padding({ top: 5, bottom: 5 })
                  .onClick(() => {
                    this.onSelectTrack(index);
                    this.showQueue = false;
                  })
              }
            }, (track: string, index: number) => `${index}-${track}`)
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 24, right: 24, top: 54, bottom: 28 })
        .backgroundColor('#0B0E14')
      }
      if (this.showMenu) {
        Column({ space: 3 }) {
          Text('设置')
            .fontSize(11)
            .fontColor('#93C5FD')
          // Whether the system media session exists; a refused session is not
          // something the user can fix, but it should not be a mystery either.
          Text(this.session.statusText())
            .fontSize(8)
            .fontColor('#6B7280')
            .maxLines(1)
          Row({ space: 6 }) {
            Text('−')
              .fontSize(16)
              .fontColor('#93C5FD')
              .width(30)
              .height(30)
              .textAlign(TextAlign.Center)
              .backgroundColor('#1B2130')
              .borderRadius(15)
              .onClick(() => {
                this.changeVolume(-0.1);
              })
            Text(`音量 ${Math.round(this.volume * 100)}%`)
              .fontSize(10)
              .fontColor('#E5E7EB')
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(16)
              .fontColor('#93C5FD')
              .width(30)
              .height(30)
              .textAlign(TextAlign.Center)
              .backgroundColor('#1B2130')
              .borderRadius(15)
              .onClick(() => {
                this.changeVolume(0.1);
              })
          }
          .width('100%')
          // Whole rows are the tap target: a 10 fp label is nearly impossible to
          // hit on a watch, so each setting owns a 24 vp tall full-width row.
          Row() {
            Text(this.sleepMinutes === 0 ? '定时关闭：关' : `定时 ${this.sleepText()}`)
              .fontSize(11)
              .maxLines(1)
              .fontColor(this.sleepMinutes === 0 ? '#E5E7EB' : '#FDE68A')
          }
          .width('100%')
          .height(22)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            const next: number = this.sleepMinutes === 0 ? 15 :
              (this.sleepMinutes === 15 ? 30 : (this.sleepMinutes === 30 ? 60 : 0));
            this.setSleepTimer(next);
          })
          Row() {
            Text(`播放模式：${this.modeLabel}`)
              .fontSize(11)
              .maxLines(1)
              .fontColor('#E5E7EB')
          }
          .width('100%')
          .height(22)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.onCycleMode();
          })
          Row() {
            Text(`歌单（${this.trackNames.length}）`)
              .fontSize(11)
              .maxLines(1)
              .fontColor('#E5E7EB')
          }
          .width('100%')
          .height(22)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.showMenu = false;
            this.showQueue = true;
          })
          Row() {
            Text('返回')
              .fontSize(11)
              .maxLines(1)
              .fontColor('#FCA5A5')
          }
          .width('100%')
          .height(22)
          .justifyContent(FlexAlign.Center)
          .onClick(() => {
            this.showMenu = false;
          })
        }
        .width(150)
        .padding(6)
        // The panel is centred in the same stack as the back button; nudging it
        // down keeps them from overlapping now that the rows are taller.
        .offset({ y: 18 })
        .backgroundColor('#151922')
        .borderRadius(10)
        .border({ width: 1, color: '#2B3446' })
      }
      if (this.showLyrics) {
        Column({ space: 2 }) {
          Text(this.name)
            .fontSize(8)
            .fontColor('#4B5563')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Center)
          if (this.lyrics.ok) {
            List({ scroller: this.lyricScroller }) {
              ForEach(this.lyrics.lines, (line: LyricLine, index: number) => {
                ListItem() {
                  Text(line.text.length > 0 ? line.text : '♪')
                    .fontSize(index === this.currentLineIndex() ? 12 : 10)
                    .fontColor(index === this.currentLineIndex() ? '#FFFFFF' : '#6B7280')
                    .fontWeight(index === this.currentLineIndex() ? FontWeight.Bold : FontWeight.Normal)
                    .width('100%')
                    .textAlign(TextAlign.Center)
                    .maxLines(3)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding({ top: 3, bottom: 3 })
              }, (line: LyricLine, index: number) => `${index}-${line.timeMs}`)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .focusable(true)
            .digitalCrownSensitivity(CrownSensitivity.MEDIUM)
            Text(this.lyricsFollow ? '跟随播放（点此关闭）' : '已停止跟随（点此恢复）')
              .fontSize(8)
              .fontColor(this.lyricsFollow ? '#4ADE80' : '#FDE68A')
              .onClick(() => {
                this.lyricsFollow = !this.lyricsFollow;
                if (this.lyricsFollow) {
                  this.lastLine = -1;
                  this.followLyrics();
                }
              })
          } else {
            Text(this.lyrics.found ? '这个歌词文件没有时间标记' : '没有同名歌词文件')
              .fontSize(12)
              .fontColor('#FFFFFF')
            Text(this.lyrics.found ? this.lyrics.path : '放一个同名 .lrc 就会显示')
              .fontSize(8)
              .fontColor('#6B7280')
              .textAlign(TextAlign.Center)
              .maxLines(3)
              .width('100%')
          }
          Text(`${fmtClock(this.positionMs)} / ${fmtClock(this.durationMs)}`)
            .fontSize(9)
            .fontColor('#6B7280')
          Row({ space: 6 }) {
            Text('●')
              .fontSize(7)
              .fontColor('#4B5563')
            Text('●')
              .fontSize(7)
              .fontColor('#93C5FD')
          }
        }
        .width('100%')
        .height('100%')
        .padding({ left: 26, right: 26, top: 46, bottom: 30 })
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#0B0E14')
      }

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
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.Horizontal, distance: 20 })
        .onActionEnd((event: GestureEvent) => {
          if (event.offsetX < -24) {
            this.showLyrics = true;
          } else if (event.offsetX > 24) {
            this.showLyrics = false;
          }
        })
    )
    .id('audio-root')
    .focusable(true)
    .defaultFocus(true)
    .focusOnTouch(true)
    .onDigitalCrown((event: CrownEvent) => {
      this.onCrown(event);
    })
  }
}














































