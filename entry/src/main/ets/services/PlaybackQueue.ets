/**
 * Play queue with the three modes every player needs.
 *
 * The queue is a list of real paths plus the index of the track playing now.
 * Modes are sequence (stop-advance to the next, wrap at the end), repeat-one and
 * shuffle. `next()` is the only place that decides, so the player, the AVSession
 * buttons and the auto-advance on completion all behave identically.
 */
export enum PlayMode {
  SEQUENCE = 0,
  REPEAT_ONE = 1,
  SHUFFLE = 2
}

export class PlaybackQueue {
  private paths: string[] = [];
  private index: number = 0;
  private mode: PlayMode = PlayMode.SEQUENCE;
  private history: number[] = [];

  setPaths(paths: string[], startAt: number): void {
    this.paths = paths;
    this.index = Math.max(0, Math.min(startAt, Math.max(0, paths.length - 1)));
    this.history = [this.index];
  }

  size(): number {
    return this.paths.length;
  }

  position(): number {
    return this.index + 1;
  }

  current(): string {
    return this.paths.length === 0 ? '' : this.paths[this.index];
  }

  currentIndex(): number {
    return this.index;
  }

  all(): string[] {
    return this.paths;
  }

  getMode(): PlayMode {
    return this.mode;
  }

  cycleMode(): PlayMode {
    this.mode = this.mode === PlayMode.SEQUENCE ? PlayMode.REPEAT_ONE :
      (this.mode === PlayMode.REPEAT_ONE ? PlayMode.SHUFFLE : PlayMode.SEQUENCE);
    return this.mode;
  }

  /** Track to play after the current one finishes; '' when the queue is done. */
  advance(auto: boolean): string {
    if (this.paths.length === 0) {
      return '';
    }
    if (auto && this.mode === PlayMode.REPEAT_ONE) {
      return this.paths[this.index];
    }
    if (this.mode === PlayMode.SHUFFLE && this.paths.length > 1) {
      let candidate: number = this.index;
      // Never repeat the track that just played: with two songs a plain random
      // pick would repeat constantly.
      for (let guard = 0; guard < 8 && candidate === this.index; guard++) {
        candidate = Math.floor(Math.random() * this.paths.length);
      }
      this.index = candidate;
      return this.paths[this.index];
    }
    if (this.index + 1 < this.paths.length) {
      this.index += 1;
      return this.paths[this.index];
    }
    if (auto) {
      // End of a sequence: stop rather than loop, which is what a queue with an
      // end is expected to do; the button still wraps.
      return '';
    }
    this.index = 0;
    return this.paths[this.index];
  }

  /** Previous track, or the current one again when it has played a while. */
  back(): string {
    if (this.paths.length === 0) {
      return '';
    }
    if (this.mode === PlayMode.SHUFFLE && this.history.length > 1) {
      this.history.pop();
      const previous: number = this.history[this.history.length - 1];
      this.index = previous;
      return this.paths[this.index];
    }
    this.index = this.index > 0 ? this.index - 1 : this.paths.length - 1;
    return this.paths[this.index];
  }

  select(position: number): string {
    if (position < 0 || position >= this.paths.length) {
      return this.current();
    }
    this.index = position;
    this.history.push(position);
    return this.paths[this.index];
  }
}
