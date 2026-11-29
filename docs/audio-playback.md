# Audio playback

Stage 6, first slice: local audio with transport controls.

## Engine

`services/AudioPlayer.ets` wraps `media.AVPlayer`:

- the file is opened with `fileIo.openSync` and handed over as `fdSrc = { fd, offset: 0, length }`; the fd is owned by the wrapper and closed on release, otherwise the player keeps reading a closed descriptor
- state is driven by the `stateChange` event: `initialized -> prepare()`, `prepared -> play()`, and `completed -> onComplete`
- `timeUpdate` feeds the position; `durationUpdate` fixes the duration once the container is parsed
- errors surface as `onError` with the numeric code, which the UI shows verbatim instead of a generic "failed"

## Constraints that shaped it

- **Background playback works.** The manifest declares `backgroundModes: ["audioPlayback"]`; the player asks for `BackgroundMode.AUDIO_PLAYBACK` when the state becomes `playing` and releases it on pause/close. The earlier "no continuous task on this wearable" finding was a missing manifest declaration, not a platform limit.
- A file that AVPlayer cannot parse must say so: the fake MP3 used in testing produces `5400106 Unsupported Format`, which the screen prints under the progress bar.
- Keep-screen-on is held while the player is open, same as the reader and viewer.

## Screen

`components/AudioViewer.ets`, all inside the inscribed square:

```
        ‹   tone.wav   1/2
              🎵
           播放中
   ▓▓▓▓▓▓▓░░░░░░░░░░░░
        0:01 / 0:03
    ⏮      ▶/⏸      ⏭
```

- previous / play-pause / next, with the list built from all `MediaKind.AUDIO` files in the current view
- finishing a track advances to the next one automatically
- the crown seeks by 10 seconds per 8 degrees (it is a media transport here, not a page turner)

## Volume

A volume row with explicit `-` / `+` buttons (10% per press) around a bar that also accepts a tap: a 5 px bar alone is not hittable on a 233 vp circle. `AVPlayer.setVolume` is applied on every state change and on each adjustment (udio-volume.png).

## No sound: the stream was muted upstream

Playback advanced but nothing was audible. The system log named the cause:

```r
AudioFramework: [CheckVolume]sessionId 101379 change to mute
AudioStreamMonitor: [OnMuteCallback] ... isMuted = 1
```r

The app asked AVPlayer for volume 1.0 (`AudioSinkFilter: set volume 1.000`) but the **system media volume was 0**. The player now reads it on open:

```ts
audio.getAudioManager().getVolumeManager().getVolumeGroupManager(audio.DEFAULT_VOLUME_GROUP_ID)
  .getVolume(audio.AudioVolumeType.MEDIA)
```r

and shows `系统媒体音量为 0，请调高音量` under the clock, with the value logged as `system media volume=0`. Raising it from inside the app is not possible: `setVolume` on the volume group requires `ohos.permission.ACCESS_NOTIFICATION_POLICY`, a system-level grant. Raise it on the watch (Control Center or Settings > Sounds).

## Verified

| Item | Result |
| --- | --- |
| real WAV plays, progress bar moves, duration 0:03 | PASS (`audio-player.png`) |
| auto-advance at end of track | PASS - tone.wav handed over to the next entry |
| unplayable container reports the code | PASS - `无法播放 (5400106)` |
| crown seek | NOT TESTED - no crown injection path on the emulator |

Open: no playlist screen, no "resume where you left off" for audio, no audio-focus handling when another app starts playing.




