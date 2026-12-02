# FFmpeg on the watch: what already exists, and what to use

Research done before writing a single line of native code, because the answer
decides whether we port FFmpeg at all.

## Candidates found

| Project | Version / date | License | What it gives you | Verdict |
| --- | --- | --- | --- | --- |
| [`@ohos/ffmpeg-kit`](https://ohpm.openharmony.cn/#/cn/detail/@ohos%2Fffmpeg-kit) (`gitcode.com/CPF-ApplicationTPC/ohos_ffmpeg_kit`) | 1.0.1, 3 versions | **LGPL-3.0** | ffmpeg-kit API: run commands, statistics callbacks | usable, but command-level |
| [`@sj/ffmpeg`](https://ohpm.openharmony.cn/#/cn/detail/@sj%2Fffmpeg) (`gitee.com/changsanjiang/ffmpeg_harmony_os`) | 2.0.2 (FFmpeg 8.0.1), 27 versions | **GPL-3.0** | `ffmpeg`/`ffprobe` as commands, concurrency | **rejected for shipping**: GPL-3.0 propagates to the whole app |
| [`ffmpeg-for-HarmonyOS`](https://github.com/Sirius-Ji/ffmpeg-for-HarmonyOS) | v0.3.2, updated 2026-11 | **none declared** | HAR + SDK zip with headers, CMake, hardware-decode base | **rejected**: no license means all rights reserved |
| [`tpc_c_cplusplus` lycium](https://gitcode.com/openharmony-sig/tpc_c_cplusplus) | recipe `FFmpeg-ff4.0` | FFmpeg LGPL-2.1+ by default | cross-compile recipes, full C API | **recommended base** |

Huawei's own guidance in the forums is consistent with this: the prebuilt
HarmonyOS FFmpeg binaries lag upstream ("only up to 6.0"), and self-compiling via
`tpc_c_cplusplus/lycium` is the documented escape hatch.

## What we actually need for a viability test

Frame-level decoding, not transcoding: `avcodec_send_packet` / `receive_frame`
in a tight loop, measuring per-frame time and RSS. That rules out pure
command-line wrappers for the probe itself, though `ffmpeg -benchmark -f null -`
is a legitimate cheap first datapoint.

Three decoders matter:

| Codec | FFmpeg native decoder | License of that decoder | Note |
| --- | --- | --- | --- |
| HEVC | `hevc` | LGPL | the one the watch cannot play natively |
| VP9 | `vp9` | LGPL | |
| AV1 | `libaom-av1` / native `av1` | BSD / LGPL | native `av1` is very slow; `libdav1d` (BSD-2) is the realistic option |

All three can be shipped under LGPL with dynamic linking, which is compatible
with this app. GPL is not needed for any of them.

## Local toolchain: cross-compiling on Windows is possible

The SDK already carries everything needed, so a separate Linux build host is not
required for a first attempt:

```
sdk/default/openharmony/native/llvm/bin/aarch64-unknown-linux-ohos-clang(.exe)
sdk/default/openharmony/native/llvm/bin/clang.exe
sdk/default/openharmony/native/sysroot/usr           <- target headers and libs
sdk/default/openharmony/native/build-tools/cmake
```

WSL (Ubuntu 24.04) is also installed but stopped; that is the fallback if the
lycium recipe insists on a Linux host.

## Decision

1. **Do not** use `@sj/ffmpeg` (GPL-3.0) or `ffmpeg-for-HarmonyOS` (no license).
2. **Build our own LGPL FFmpeg**, minimal: `--disable-everything` plus
   `hevc`, `vp9`, `av1` (native first, `libdav1d` only if the native decoder
   proves too slow), the mov/matroska/ivf demuxers, and the rawvideo/`null`
   muxers. Expected size with `-Os` and stripped symbols: a few MB, which
   matters on a watch.
3. **Attribution**: FFmpeg is LGPL-2.1-or-later; the probe and any future
   integration must ship the license text, the exact configure line, and a note
   in `THIRD-PARTY-NOTICES.md`. If `libdav1d` is used, its BSD-2 notice goes
   there too. Anything copied from `tpc_c_cplusplus` keeps its own notice.
4. If `@ohos/ffmpeg-kit` (LGPL-3.0) turns out to expose a frame-level API, it is
   an acceptable alternative for the probe and saves the cross-compile step -
   worth a ten-minute check of its HAR before committing to a build.

## The @ohos/ffmpeg-kit HAR, opened

Downloaded (`ffmpeg-kit-1.0.1.har`, 19 MB gzip, 46 MB of tar) and extracted:

```
package/libs/arm64-v8a/libffmpegkit_napi.so   2.80 MB
package/libs/arm64-v8a/libc++_shared.so       1.20 MB
package/libs/arm64-v8a/libomp.so              0.70 MB
package/libs/arm64-v8a/libomptarget.so        0.10 MB
```

The NAPI surface (`src/main/cpp/types/libffmpegkit/Index.d.ts`) is **command
level only**:

```ts
FFmpegSessionCreateWithOneArguments(arguments) => Object
FFmpegSessionExecute(sessionId, cb) / FFmpegSessionExecuteAsync(sessionId)
FFprobeSessionCreateWithOneArguments / GetMediaInformation
RegisterStatisticCallback / EnableLogCallback / CancelSession
```

There is no `avcodec` handle, no packet/frame API, so per-frame timing cannot be
measured through this package. What it *does* give is a decode benchmark: an
`ffmpeg -benchmark -i <file> -f null -` session plus `RegisterStatisticCallback`
reports `speed=` and frames per second, which is enough for a first viability
answer without writing native code.

License: LGPL-3.0 (declared in the package metadata and the bundled LICENSE),
which is compatible with this app as long as it stays a separate dynamically
loaded `.so` and the notice is shipped.

## The package does not run: measured on the watch

The probe app (`Files_Probe`, bundle `io.github.leggerezza.Files.probe`) was built
with `@ohos/ffmpeg-kit@1.0.1`, installed, and run. It fails at the first call:

```
FfProbe: getFFmpegVersion failed: the requested module '@normalized:Y&&&libffmpegkit_napi.so&'
         does not provide an export name 'GetFFmpegVersion' which imported by
         '&@ohos/ffmpeg-kit/src/main/ets/components/FFmpegMethod&1.0.1'
FfProbe: exec failed: ... does not provide an export name 'FFmpegSessionCreateWithOneArguments'
```

The library loads but exposes nothing, so the NAPI module never initialised. The
reason is in its dynamic dependencies:

```
$ llvm-readelf -d libs/arm64-v8a/libffmpegkit_napi.so | grep NEEDED
libavcodec.so.60  libavdevice.so.60  libavfilter.so.9  libavformat.so.60
libavutil.so.58   libpostproc.so.57  libswresample.so.4 libswscale.so.7
libx264.so.164    libx265.so.215     libdav1d.so.7      libopenh264.so.7
libgnutls.so.30   libnettle.so.6     libhogweed.so.4    libgmp.so.10
libass.so.9       libfreetype.so.6   libharfbuzz.so.0   libfribidi.so.0
libunibreak.so.5  libpng16.so.16     libxml2.so.2       libglib-2.0.so.0
libbrotlidec.so.1 libbrotlienc.so.1  libbrotlicommon.so.1 libfftw3f.so.3
libfftw3f_threads.so.3 libmp3lame.so.0 libchromaprint.so.1 libxvidcore.so.4
liblzma.so.5      libpcre2-8.so.0    libintl.so.8       libidn2.so.0
libtasn1.so.6     libaki_jsbind.so   libuv.so           libomp.so
libomptarget.so   libc++_shared.so   ... (45 in total)
```

The HAR ships only `libffmpegkit_napi.so`, `libaki_jsbind.so`, `libc++_shared.so`,
`libomp.so` and `libomptarget.so`. **All 30-odd FFmpeg and system dependencies are
missing**, so `dlopen` cannot resolve them and the module object stays empty.

This is a packaging defect in `@ohos/ffmpeg-kit@1.0.1`, not a configuration
mistake on our side: the package simply cannot be used as published.
## First numbers from the watch (measurement only, GPL package)

`@sj/ffmpeg@2.0.2` was installed **only** in the probe app to answer one
question: can this device decode HEVC, VP9 and AV1 in software fast enough to
matter? Nothing from it goes near the main app, and it will be removed from the
probe once the question is answered.

Build inside the package: `ffmpeg version 8.0.1`, configured with
`--enable-gpl --enable-version3 --enable-libx264 --enable-libx265 --enable-libaom`.

Clips: 640x360, 30 fps, 3 s (HEVC, VP9) and 2 s (AV1), decoded with
`ffmpeg -benchmark -i <file> -f null -` - decode only, no scaling, no rendering.

| Clip | Frames | Real time | `speed=` | Decode fps | `maxrss` |
| --- | --- | --- | --- | --- | --- |
| HEVC 640x360 30fps | 90 | 0.529 s | **6.25x** | ~170 | 137.9 MB |
| VP9 640x360 30fps | 90 | 0.306 s | **10.9x** | ~294 | 137.5 MB |
| AV1 640x360 30fps | 60 | 0.850 s | **2.38x** | ~70 | 167.3 MB |

At 30 fps, real-time playback needs 30 decoded frames per second. All three
clear that bar by a wide margin at 640x360, even AV1.

**The risk is memory, not speed**: peak RSS is 137-167 MB for a single 640x360
decode, on a watch. Any integration has to be judged against the app's real
memory budget, and a 640x360 clip is the easy case - 1280x720 would scale the
working set further.

Caveats, stated plainly: this measured decoding only. Real playback adds colour
conversion, scaling and frame presentation, and the watch would also be running
the UI. These numbers say the decoders are viable; they do not say a player is.
## Blocker: signing a separate probe app

Automatic signing in this workspace is bound to the bundle name
`io.github.leggerezza.files` (`default_Files_*.p7b` under `~/.ohos/config`). A
second application with its own bundle name needs its own profile, and that is
minted by DevEco when the project is opened and signed in - it cannot be produced
from the command line.

Options, in order of preference:

1. Open `HWWatchFiles-FFmpeg-probe` once in DevEco and let it generate automatic
   signing (one click), then everything else can be done from the CLI.
2. Temporarily build the probe with the *existing* bundle name, install it over
   the main app, run the measurements, then reinstall the normal build. Works,
   but it replaces the user's app on the watch for the duration.
3. Skip the probe app: build the minimal LGPL FFmpeg and measure through the
   main app's own NAPI module - which contradicts "do not touch the main
   project", so it is not recommended.
## Next steps (only after this is agreed)

- F0: probe app skeleton (separate project), native `libavcodec` load test,
  NAPI call, ABI report on the watch.
- F1: minimal LGPL configure + build, `avcodec_version()` reported from the watch.
- F2: offscreen decode of one HEVC, one VP9, one AV1 sample; per-frame timing,
  RSS, CPU; errors recorded verbatim.

Nothing here is integrated into the main project, and the main project is not
touched by the probe.



