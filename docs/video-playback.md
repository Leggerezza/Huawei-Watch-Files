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

## Why it is not verified yet

The sample is a **6 s, 320x240, H.264 Constrained Baseline + AAC** MP4 generated with ffmpeg (`out/sample-h264.mp4`, 93 KB), so the file itself is sane - ffmpeg plays it and reports the expected streams.

On the wearable emulator the app answers:

```
WatchVideo: player error 5400106 Unsupported Format:
  CONTAINER_ERR-null-unsupport interface, unsupport container format type
```

That is the demuxer refusing the container, not a code path failure: the same AVPlayer instance plays MP3 audio from the same sandbox by fd, so the wrapper works. The emulator image apparently ships without the MP4/TS demuxers.

A `.ts` remux was attempted as a control; the upload session had expired before it landed, so the control is inconclusive.

**Conclusion: the code is complete and compiles, but video playback is NOT TESTED.** It needs the physical watch, which has the H.264 hardware decoder this project was designed around.

## What to check on hardware

1. `out/sample-h264.mp4` plays, progress advances, audio audible.
2. A 1080p H.264 clip decodes (the spec claims a hardware decoder).
3. `5400106` shows as `设备不支持该容器的视频` rather than a raw code.
4. Crown seek and the previous/next strip.

## Open

- No full-screen/rotation handling; the picture is fixed to the square.
- Subtitles, playback speed and resume-position are not implemented.
- The background task for video is not requested; only audio declares `audioPlayback` in the manifest, and a video that keeps decoding with the screen off would need the same treatment (and a notification).
