import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * Thin wrapper around AVPlayer for local audio.
 *
 * The file is opened as an fd and handed over as `fdSrc`; the fd must stay open
 * for the whole playback, so it is owned here and closed on release.
 *
 * Two rules keep this honest when tracks change quickly:
 *   1. every player gets a generation number, and a callback from an older
 *      generation is dropped - otherwise the player that is being replaced keeps
 *      reporting time and state into the new track's UI;
 *   2. listeners are detached before release, so a released player cannot fire.
 */
export class AudioPlayer {
  private player: media.AVPlayer | null = null;
  private file: fs.File | null = null;
  private prepared: boolean = false;
  private generation: number = 0;

  onState: (state: string) => void = () => {
  };
  onTime: (positionMs: number, durationMs: number) => void = () => {
  };
  onError: (message: string) => void = () => {
  };
  onComplete: () => void = () => {
  };

  async open(realPath: string, size: number): Promise<void> {
    await this.release();
    const generation: number = this.generation;
    try {
      this.file = fs.openSync(realPath, fs.OpenMode.READ_ONLY);
      const player: media.AVPlayer = await media.createAVPlayer();
      if (generation !== this.generation) {
        // A newer open/release happened while createAVPlayer was awaiting; this
        // player was never published, so drop it instead of leaking it.
        try {
          fs.closeSync(this.file);
        } catch (e) {
        }
        this.file = null;
        await player.release();
        return;
      }
      this.player = player;
      this.prepared = false;
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (generation !== this.generation) {
          return;
        }
        if (state === 'initialized') {
          // Must be set here: assigning audioRendererInfo while idle answers
          // 5400102 'current state is not initialized'.
          const info: audio.AudioRendererInfo = {
            usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
            rendererFlags: 0
          };
          player.audioRendererInfo = info;
          player.prepare();
        } else if (state === 'prepared') {
          this.prepared = true;
          this.onState('prepared');
          this.onTime(player.currentTime, player.duration);
          player.play();
        } else if (state === 'playing') {
          this.onState('playing');
          this.onTime(player.currentTime, player.duration);
        } else if (state === 'paused') {
          this.onState('paused');
        } else if (state === 'completed') {
          this.onState('completed');
          this.onComplete();
        } else if (state === 'error') {
          this.onState('error');
        }
      });
      player.on('timeUpdate', (time: number) => {
        if (generation !== this.generation) {
          return;
        }
        this.onTime(time, player.duration);
      });
      player.on('durationUpdate', (duration: number) => {
        if (generation !== this.generation) {
          return;
        }
        this.onTime(player.currentTime, duration);
      });
      player.on('error', (err: BusinessError) => {
        if (generation !== this.generation) {
          return;
        }
        hilog.warn(0x0100, 'WatchAudio', 'player error %{public}s', `${err.code} ${err.message}`);
        this.onError(`${err.code}`);
      });
      player.fdSrc = { fd: this.file.fd, offset: 0, length: size };
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchAudio', 'open failed %{public}s', `${err.code} ${err.message}`);
      if (generation === this.generation) {
        this.onError(err.message !== undefined ? err.message : '无法打开');
      }
      await this.release();
    }
  }

  async toggle(): Promise<void> {
    if (this.player === null || !this.prepared) {
      return;
    }
    if (this.player.state === 'playing') {
      await this.player.pause();
    } else if (this.player.state === 'paused' || this.player.state === 'completed') {
      await this.player.play();
    }
  }

  setVolume(volume: number): void {
    if (this.player !== null) {
      try {
        this.player.setVolume(Math.min(1, Math.max(0, volume)));
      } catch (e) {
      }
    }
  }

  seekMs(positionMs: number): void {
    if (this.player !== null && this.prepared) {
      this.player.seek(Math.max(0, positionMs));
    }
  }

  async release(): Promise<void> {
    this.generation += 1;
    const player: media.AVPlayer | null = this.player;
    this.player = null;
    this.prepared = false;
    if (player !== null) {
      try {
        player.off('stateChange');
        player.off('timeUpdate');
        player.off('durationUpdate');
        player.off('error');
      } catch (e) {
      }
      try {
        await player.release();
      } catch (e) {
      }
    }
    const file: fs.File | null = this.file;
    this.file = null;
    if (file !== null) {
      try {
        fs.closeSync(file);
      } catch (e) {
      }
    }
  }
}

export function fmtClock(ms: number): string {
  if (ms <= 0) {
    return '0:00';
  }
  const total: number = Math.floor(ms / 1000);
  const m: number = Math.floor(total / 60);
  const s: number = total % 60;
  return `${m}:${`${s}`.padStart(2, '0')}`;
}
