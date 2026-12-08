# Signing and test installs

## The Huawei debug certificate expired

The debug signing material DevEco generated for `io.github.leggerezza.files` was
issued on 2026-11-24 and expired on **2026-12-08 21:57** (debug certificates live
14 days):

```
Error Message: The certificate has expired! NotAfter: Tue Dec 08 21:57:01 CST 2026
```

Compilation is unaffected - the failure happens in the signing task, after ArkTS
compiles cleanly - but a build cannot be installed on the watch until the
certificate is renewed.

### How to renew

1. Open DevEco Studio on this project.
2. `File > Project Structure > Signing Configs`.
3. Tick **Automatically generate signature** (requires a Huawei ID login).
4. Build once; DevEco writes a fresh `.p12/.cer/.p7b` into `~/.ohos/config` and
   updates `build-profile.json5`.

No project file has to change.

## Why the OpenHarmony debug keys do not help

The SDK ships `OpenHarmony.p12` and `hap-sign-tool.jar`, so a HAP can be signed
locally - but the app certificate in that keystore is **self-signed**
(issuer == subject: `CN=OpenHarmony Application Release`), so the tool rejects the
chain with `verify certificate chain failed! Signature does not match`. Even with
a hand-built chain a Huawei production device would not trust the OpenHarmony
root. This route was tried and abandoned; no script for it is kept.

## Test builds under the probe identity

`tools/Build-Probe.ps1` exists for one purpose: the `Files_Probe` project holds a
certificate issued 2026-12-02 (valid until 2026-12-16). The script temporarily
rewrites `AppScope/app.json5` to bundle `io.github.leggerezza.Files.probe` and
points the signing config at that material, builds, and restores both files.

The resulting HAP is a **separate application**. It does not touch the installed
`io.github.leggerezza.files` or its data, and its sandbox is empty, so media has to
be uploaded to it again before the player can be exercised.

Use it only while the real certificate is unavailable:

```
powershell -ExecutionPolicy Bypass -File .\tools\Build-Probe.ps1
hdc install -r entry\build\default\outputs\default\entry-default-signed.hap
```
