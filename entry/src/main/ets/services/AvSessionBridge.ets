import { common, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TrackMeta } from './TrackMeta';

/**
 * System media session. This is what lets the watch's media controls, the
 * lock-screen card and Bluetooth buttons drive our player instead of a second
 * player of the system's own.
 *
 * Everything here is best effort: this image grants no guarantee that a session
 * can be created, and a missing session must never break playback. Every call
 * is therefore wrapped, and failures are logged once rather than thrown.
 */
export class AvSessionBridge {
  private session: avSession.AVSession | null = null;
  private failed: boolean = false;
  private active: boolean = false;
  private lastError: string = '';

  onPlay: () => void = () => {
  };
  onPause: () => void = () => {
  };
  onNext: () => void = () => {
  };
  onPrev: () => void = () => {
  };
  onSeek: (ms: number) => void = () => {
  };

  async init(ctx: common.UIAbilityContext): Promise<void> {
    if (this.session !== null || this.failed) {
      return;
    }
    try {
      this.session = await avSession.createAVSession(ctx, 'watch-files-player', 'audio');
      await this.session.activate();
      this.session.on('play', () => {
        this.onPlay();
      });
      this.session.on('pause', () => {
        this.onPause();
      });
      this.session.on('playNext', () => {
        this.onNext();
      });
      this.session.on('playPrevious', () => {
        this.onPrev();
      });
      this.session.on('seek', (ms: number) => {
        this.onSeek(ms);
      });
      this.setLaunchAbility(ctx);
      this.active = true;
      this.lastError = '';
      hilog.info(0x0100, 'WatchSession', 'session ready');
    } catch (e) {
      this.failed = true;
      const err: BusinessError = e as BusinessError;
      this.lastError = `${err.code} ${err.message}`;
      hilog.warn(0x0100, 'WatchSession', 'session unavailable: %{public}s', `${err.code} ${err.message}`);
    }
  }

  /** Makes the watch's media card able to bring the app back. */
  private setLaunchAbility(ctx: common.UIAbilityContext): void {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    try {
      const info: wantAgent.WantAgentInfo = {
        wants: [
          {
            bundleName: ctx.abilityInfo.bundleName,
            abilityName: ctx.abilityInfo.name
          }
        ],
        actionType: wantAgent.OperationType.START_ABILITIES,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      wantAgent.getWantAgent(info).then((agent: Object) => {
        if (this.session !== null) {
          this.session.setLaunchAbility(agent).catch(() => {
          });
        }
      });
    } catch (e) {
    }
  }

  /**
   * One line the player can show: whether the system media session exists.
   * A session this device refuses is not an error the user can fix, but knowing
   * which it is turns a guess into a fact.
   */
  statusText(): string {
    if (this.active) {
      return '媒体会话：已连接';
    }
    if (this.failed) {
      return this.lastError.length > 0 ? `媒体会话：不可用（${this.lastError}）` : '媒体会话：不可用';
    }
    return '媒体会话：未创建';
  }
  setTrack(meta: TrackMeta, fallbackTitle: string, durationMs: number): void {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    const data: avSession.AVMetadata = {
      assetId: meta.title.length > 0 ? meta.title : fallbackTitle,
      title: meta.title.length > 0 ? meta.title : fallbackTitle,
      artist: meta.artist,
      album: meta.album,
      duration: durationMs
    };
    // The system card shows the same art the player shows, when there is one.
    if (meta.cover !== null) {
      data.mediaImage = meta.cover;
    }
    session.setAVMetadata(data).catch((err: BusinessError) => {
      hilog.warn(0x0100, 'WatchSession', 'metadata failed: %{public}s', `${err.code}`);
    });
  }

  setPlaying(playing: boolean): void {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    session.setAVPlaybackState({
      state: playing ? avSession.PlaybackState.PLAYBACK_STATE_PLAY :
        avSession.PlaybackState.PLAYBACK_STATE_PAUSE
    }).catch(() => {
    });
  }

  /** Mirrors the queue mode onto the system card's transport controls. */
  setLoopMode(mode: number): void {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    const loop: avSession.LoopMode = mode === 1 ? avSession.LoopMode.LOOP_MODE_SINGLE :
      (mode === 2 ? avSession.LoopMode.LOOP_MODE_SHUFFLE : avSession.LoopMode.LOOP_MODE_SEQUENCE);
    session.setAVPlaybackState({ loopMode: loop }).catch(() => {
    });
  }

  setPosition(ms: number): void {
    const session: avSession.AVSession | null = this.session;
    if (session === null) {
      return;
    }
    session.setAVPlaybackState({
      position: { elapsedTime: Math.max(0, ms), updateTime: Date.now() }
    }).catch(() => {
    });
  }

  async release(): Promise<void> {
    const session: avSession.AVSession | null = this.session;
    this.session = null;
    if (session === null) {
      return;
    }
    try {
      session.off('play');
      session.off('pause');
      session.off('playNext');
      session.off('playPrevious');
      session.off('seek');
      await session.destroy();
    } catch (e) {
    }
  }
}



