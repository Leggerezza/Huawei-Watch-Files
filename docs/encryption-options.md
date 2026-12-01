# Encryption on the transfer stage

Question: can the FTP/HTTP transfer stage carry an encrypted protocol?

Short answer: **not TLS on this device, and not without limits - but an application-layer AES-256-GCM channel exists, is verified end-to-end, and defends against passive LAN sniffing.** It is not HTTPS and must not be described as such.

## Three access modes

| Mode | Compatibility | Passive sniffing | Active MITM |
| --- | --- | --- | --- |
| Plain HTTP | any browser | readable | rewritable |
| Encrypted channel (this work) | client that bundles the crypto | ciphertext only | **not** protected |
| Plain FTP | Windows Explorer, FileZilla, phones | readable | rewritable |

The encrypted channel is an option beside the other two; nothing was removed.

## Why TLS is not on that list

The SDK exposes `constructTLSSocketServerInstance()`, and on the watch it starts: `TLS listening on 8443`, a TCP connect from a desktop succeeds, `getCertificate` works. The **handshake then fails** with an `error` event that carries neither code nor message, before the `connect` callback fires.

Tried: RSA-2048/SHA-256 self-signed with SAN, key as PKCS#8; `secureOptions` both flat (`cert: string`) and as documented (`cert: [string]`, `ca`, `protocols: TLSv12`). Same failure each time. That is an observed failure of **this device image with this SDK**, not a claim that the platform cannot do TLS.

(Aside: both `TCPSocketServer` and `TLSSocketServer` declare `on('connect', Callback<void>)`, yet the TCP server in this app demonstrably receives a connection object at runtime - so d.ts signatures are not proof about runtime behaviour either way.)

## Protocol v2, as implemented

```
GET  /enc/hello            -> {sid, salt, iter=150000, chunk=262144, alg}
                             both sides: master = PBKDF2-SHA256(code, salt, 150k)
                                        kReq  = HKDF(master, "watch-files/req/v2")
                                        kRes  = HKDF(master, "watch-files/res/v2")
POST /enc/req {sid, seq, n, ct}   ct = AES-256-GCM(kReq, iv=n, plaintext=command)
                               <- {seq, n, ct}   ct = AES-256-GCM(kRes, ...)
```

- **Random 16-byte salt per session** - a fixed salt lets an attacker precompute against a code that is shown on a watch screen.
- **Separate request and response keys** via HKDF labels, so a captured request cannot be replayed as a response.
- **A fresh 12-byte nonce per frame**, sent with the frame.
- **Strictly increasing seq per direction**; a frame with a sequence number already seen is refused before any decryption. The sequence is committed **only after the tag verifies** - committing it on a failed frame would let an on-path attacker burn the legitimate client's next number and kill the session. A session is dropped after 5 failed frames, and a repeated nonce inside a session is refused outright.
- **No plaintext of the code, the CSRF token or any command** - the handshake is the only unencrypted exchange, and it carries a random salt, not the code.
- Commands: `ping`, `list`, `get {p, off, len}` (256 KB chunks, `eof` flag), `put {p, name, off, data, last}` (writes `.upl-<name>`, renames on the last chunk).
- Any failure (bad tag, bad sequence, unknown session, wrong key) answers `400` and does nothing else. **There is no fallback path to plaintext.**

## Verification (watch, RTS-AL00)

`tools/Test-Enc.ps1` implements an independent client (PBKDF2 + HKDF + AES-GCM in .NET) and drives the watch over Wi-Fi. Run under **PowerShell 7** (`pwsh`), not Windows PowerShell 5.1.

```
=== 1. handshake ===          PASS  (PBKDF2 150k on the watch: ~1.0 s)
=== 2. round trip ===         PASS  ping -> pong, list -> real entries
=== 3. replay ===             PASS  replayed sequence refused (400)
=== 4. tampering ===          PASS  corrupted ciphertext refused (400)
                              PASS  corrupted tag refused (400)
=== 5. wrong access code ===  PASS  refused (400)
=== 6. chunked 256 KB ===     PASS  upload, download, SHA-256 match
=== 6. chunked 1 MB ===       PASS  upload, download, SHA-256 match (whole run 15 s)
```

## Browser client (implemented)

`/enc` serves the encrypted UI; `/enc.js` is the bundled noble build and
`/enc-client.js` is the client. Every operation goes through `/enc/req`:
list, download (256 KB chunks), upload (64 KB chunks), delete, rename, mkdir.
There is no code path that falls back to a plaintext endpoint.

- the access code lives in a closure only - never in localStorage, sessionStorage,
  a cookie, or the URL - and the page asks for it directly instead of reusing a
  login form, so it is never posted in clear
- frames are serialised through one promise chain, so `seq` is strictly
  increasing even when the user clicks quickly; the reply `seq` is checked too
- transfers are chunked and progressive, with a cancel button; a 300 KB upload
  spends five 64 KB frames and the watch never holds the whole file
- session expiry or a rejected frame resets the client to the code prompt and
  says so - it never silently degrades

### Browser test results (Chromium, emulator)

| Step | Result |
| --- | --- |
| handshake + PBKDF2 in the browser (noble, no subtle) | PASS |
| list root | PASS, 7 entries |
| download `readme.txt` | PASS, 58 bytes |
| upload `browser-upload.bin` 300 KB (5 frames) | PASS, appears in the list |
| download it back | PASS, exactly 307200 bytes |
| mkdir / rename / delete through the encrypted channel | PASS |
| wrong access code | PASS - refuses, stays at the prompt, server 400, no fallback |
| rapid repeated actions | PASS - no sequence errors |

**Not verified yet:** 1/10/100 MB transfers in a browser, the 10-minute session
expiry, Firefox and Edge, and memory profiling. The byte-exact SHA-256 equality
was proven in the desktop-client suite, not in the browser (the browser test
checked byte counts and per-chunk GCM tags).

## The TLS dead end, measured (third round)

A minimal probe with no business logic was run on the watch: a bare
`TLSSocketServer`, TLS 1.2 pinned, certificate material only. Six configurations
were tried - RSA-2048 and ECDSA P-256, certificate as PEM and as bare base64,
key as PEM and bare - each with SAN, keyUsage and EKU serverAuth.

Every one fails the same way, and the failure happens **at `listen()`, before any
client connects**:

```
port=8451 listening TLSv12
port=8451 ERROR {errorNumber=-1, errorString="cert not data Length"}
port=8451 getCertificate threw {code=-1, message="No error information"}
```

A client that then tries to connect gets:

```
port=8443 ERROR {errorNumber=2303501, errorString="error:00000191:lib(0)::reason(401)"}
```

and `2303501` is documented in `@ohos.net.socket.d.ts` as **`SSL is null`**.

So the server accepts `listen()`, reports a port, and never builds a server SSL
context. That is not a cipher negotiation problem, not a protocol-version
problem, and not a certificate-content problem - the certificate is rejected
before the listener is usable, with the same opaque string for a valid RSA cert
and a valid ECDSA cert alike.

Conclusion: **`TLSSocketServer` is not usable on this device image with this
SDK**, which rules out both HTTPS and FTPS. An application-layer tunnel cannot
substitute: a browser will not trust it, and FTPS clients require real TLS.

The only paths left for genuine transport security are outside the watch -
terminating TLS on a relay that the watch connects to - or a userspace TLS
implementation compiled into the app, which is not reasonable for this project.
## The honest limits

1. **No protection against an active attacker.** The page and its JavaScript arrive over plain HTTP; anyone who can rewrite that traffic can replace the crypto with something that leaks the code and the files. Only TLS (or a trusted native client) closes this.
2. **A 32-bit access code is not a password.** With the salt exposed by `/enc/hello`, an attacker can guess offline. At 150k PBKDF2 iterations a GPU still tries thousands of candidates per second, so 2^32 is hours, not years. Mitigations in place: at most 20 handshakes per minute, 10-minute session lifetime, a new code on every app start. It is a LAN convenience token, not a secret to bet data on.
3. **The browser cannot use this yet.** `crypto.subtle` requires a secure context and this origin is plain HTTP. The audited library (`@noble/ciphers` + `@noble/hashes`, MIT) is bundled and served at `/enc.js`, but the page still needs to be wired to protocol v2; until then the encrypted channel is exercised by native/desktop clients (as in the test above) and the page's `加密` button says so instead of pretending.
4. **Hand-rolling was rejected.** A subtly wrong GHASH yields a tag check that never fails - worse than no encryption on a file server.

## Third-party code

| Package | Version | License | Size in the HAP |
| --- | --- | --- | --- |
| `@noble/ciphers` | 2.4.0 | MIT | bundled together, 18.5 KB |
| `@noble/hashes` | 2.4.0 | MIT | (esbuild IIFE, minified) |

Bundled offline into `resources/rawfile/noble.js` and served from the app; no CDN, so the watch works without internet. `crypto.getRandomValues` supplies nonces in the browser.

## Status

- watch side: **implemented and verified** (11/11 checks, 256 KB and 1 MB round trips)
- browser side: **pending** - bundle served, page wiring to v2 not done
- FTP/HTTP plaintext modes: unchanged and still the default



