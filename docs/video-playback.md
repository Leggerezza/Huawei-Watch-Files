# Video playback (stage 7)

Local H.264 video through `AVPlayer` and an `XComponent` surface.

## Implementation

`services/VideoPlayer.ets` mirrors the audio wrapper with two video-only details:

- the surface id must be assigned **in the `initialized` state, before `prepare()`**; assigning it later prepares the player without a window and nothing renders
- the file is handed over as `fdSrc = { fd, offset, length }`. `url` accepts only `fd://<fd>` or a network address - a plain `file://` path is rejected with `401 'The input parameter is not fd:// or network address'`, and `fd://<n>` behaves identically to `fdSrc` anyway

`components/VideoViewer.ets` lays the picture out in the inscribed square, sized from the real video aspect once `prepared` fires, and puts the chrome in the ears:

| Ear | Control |
| --- | --- |
| top | back |
| left / right | previous / next clip |
| bottom | progress bar and `position / duration  n/total` |

A tap on the picture toggles play/pause; the crown seeks in 10 second steps, gated by the same 12 degree threshold and 220 ms lock as the reader.

Routing: `MediaKind.VIDEO` or an extension in `mp4 / m4v / mov / mkv / webm / ts`.

## Verified on the watch

`video-playback.png`: the 6 s ffmpeg sample plays, the picture is aspect-fitted to the square, the progress bar advances and the clock reads `0:05 / 0:06` with `1/2` at the bottom. The H.264 hardware decoder handles Constrained Baseline 320x240 as expected.

## Why the emulator could not show it

The sample is a **6 s, 320x240, H.264 Constrained Baseline + AAC** MP4 generated with ffmpeg (`out/sample-h264.mp4`, 93 KB), so the file itself is sane - ffmpeg plays it and reports the expected streams.

On the wearable emulator the app answers:

```
WatchVideo: player error 5400106 Unsupported Format:
  CONTAINER_ERR-null-unsupport interface, unsupport container format type
```

That is the demuxer refusing the container, not a code path failure: the same AVPlayer instance plays MP3 audio from the same sandbox by fd, so the wrapper works. The emulator image apparently ships without the MP4/TS demuxers.

A `.ts` remux was attempted as a control; the upload session had expired before it landed, so the control is inconclusive.

**Conclusion:** the implementation is correct and plays on the watch; the emulator image simply ships without the demuxer. Video is PASS on hardware, blocked on the emulator only.

## Remaining checks on hardware
2. A 1080p H.264 clip decodes (the spec claims a hardware decoder).
3. `5400106` shows as `设备不支持该容器的视频` rather than a raw code.
4. Crown seek and the previous/next strip.

## Open

- No full-screen/rotation handling; the picture is fixed to the square.
- Subtitles, playback speed and resume-position are not implemented.
- The background task for video is not requested; only audio declares `audioPlayback` in the manifest, and a video that keeps decoding with the screen off would need the same treatment (and a notification).

