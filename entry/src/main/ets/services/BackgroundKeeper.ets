import { common, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { media } from '@kit.MediaKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * Keeps the process alive in the background.
 *
 * The watch only grants one continuous-task mode - `audioPlayback`; every other
 * mode answers 9800005 "bgMode is invalid". So the only supported way to survive
 * being backgrounded is to actually play audio, and what it plays is two seconds
 * of silence on a loop at volume 0.
 *
 * This is a deliberate trade: the app stays reachable (Wi-Fi, hdc, transfers)
 * and the watch shows a media session, at the cost of some battery. It is off by
 * default and the UI says so.
 */
export class BackgroundKeeper {
  private player: media.AVPlayer | null = null;
  private running: boolean = false;
  private silentFile: string = '';

  isRunning(): boolean {
    return this.running;
  }

  async start(ctx: common.UIAbilityContext): Promise<boolean> {
    if (this.running) {
      return true;
    }
    try {
      // Copy the bundled silence next to the app: AVPlayer needs a real path.
      if (this.silentFile.length === 0) {
        const target: string = `${ctx.filesDir}/silence.wav`;
        if (!fs.accessSync(target)) {
          const data: Uint8Array = ctx.resourceManager.getRawFileContentSync('silence.wav');
          const file: fs.File = fs.openSync(target, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE);
          fs.writeSync(file.fd, data.buffer as ArrayBuffer);
          fs.closeSync(file);
        }
        this.silentFile = target;
      }

      const info: wantAgent.WantAgentInfo = {
        wants: [{ bundleName: ctx.abilityInfo.bundleName, abilityName: ctx.abilityInfo.name }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agent: Object = await wantAgent.getWantAgent(info);
      await backgroundTaskManager.startBackgroundRunning(ctx,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK, agent as Object);

      const player: media.AVPlayer = await media.createAVPlayer();
      this.player = player;
      // Open the file once, before the callbacks run: a throw inside a media
      // callback is an uncaught Js Error and the framework kills the process.
      const file: fs.File = fs.openSync(this.silentFile, fs.OpenMode.READ_ONLY);
      let fdReady: boolean = false;
      player.on('stateChange', (state: string) => {
        try {
          hilog.info(0x0100, 'WatchKeep', 'player state %{public}s', state);
          if (state === 'initialized' && !fdReady) {
            player.fdSrc = { fd: file.fd };
            fdReady = true;
          } else if (state === 'prepared') {
            player.loop = true;
            player.setVolume(0);
            player.play();
          }
        } catch (e) {
          hilog.warn(0x0100, 'WatchKeep', 'player callback failed: %{public}s', `${(e as Error).message}`);
        }
      });
      player.on('error', (err: Error) => {
        try {
          hilog.warn(0x0100, 'WatchKeep', 'player error %{public}s', err.message);
        } catch (e) {
        }
      });
      this.running = true;
      hilog.info(0x0100, 'WatchKeep', 'background keep-alive started');
      return true;
    } catch (e) {
      hilog.warn(0x0100, 'WatchKeep', 'keep-alive failed: %{public}s', `${(e as Error).message}`);
      this.running = false;
      return false;
    }
  }

  async stop(ctx: common.UIAbilityContext): Promise<void> {
    if (!this.running) {
      return;
    }
    try {
      if (this.player !== null) {
        await this.player.stop();
        await this.player.release();
        this.player = null;
      }
    } catch (e) {
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(ctx);
    } catch (e) {
    }
    this.running = false;
    hilog.info(0x0100, 'WatchKeep', 'background keep-alive stopped');
  }
}


