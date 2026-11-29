# Encryption on the transfer stage

Question: can the FTP/HTTP transfer stage carry an encrypted protocol?

Short answer: **not TLS, but application-layer encryption over the HTTP path is possible.** The evidence and the design follow.

## TLS server: not possible on this SDK

`@ohos.net.socket` does expose a TLS **server**:

```ts
function constructTLSSocketServerInstance(): TLSSocketServer;
interface TLSSocketServer {
  listen(options: TLSConnectOptions): Promise<void>;
  close(): Promise<void>;
  getState(): Promise<SocketStateBase>;
  setExtraOptions(options: TCPExtraOptions): Promise<void>;
  getCertificate(): Promise<X509CertRawData>;
  getProtocol(): Promise<string>;
  on(type: 'connect' | 'close', callback: Callback<void>): void;   // no argument
  on(type: 'error', callback: ErrorCallback): void;
}
```

The blocking detail is the `connect` callback type: `Callback<void>`. It carries **no connection object**, and the interface has no `message` event, no `send`, and no `getConnection`. A `TLSSocketConnection` with `send`/`close`/`on('message')` exists only on the **client** side, created by `TLSSocket.connect()`.

In other words the SDK can open a TLS listening socket and report its certificate and negotiated protocol, but it gives the application no way to read a request or write a response. An HTTPS server, or FTPS (`AUTH TLS` + `PROT P`), cannot be built on that.

A probe confirmed the practical behaviour: with a self-signed certificate the server reports `TLS listening on 8443`, a TCP connect from the PC succeeds, the client's handshake then stalls and the server fires `error` with no code, because there is nothing to feed the handshake's application data to.

Two secondary lessons from the probe, worth keeping:

- `AVPlayer`/socket style APIs that take PEM want the **key in PKCS#8** (the `PRIVATE KEY` label). A PKCS#1 key under that label fails with an empty error.
- PEM files written into `resources/rawfile` were removed from the build tree by the host's security software; a source constant survived. Anything certificate-shaped has to live in code or a non-PEM extension.

## What can be encrypted: the HTTP path

The web UI is the one channel where this app controls both ends - the server and the page it serves. That makes application-layer encryption viable without TLS:

| Piece | Design |
| --- | --- |
| Key material | the one-time access code (6 hex) is already shown on the watch and typed in the browser; derive a 256-bit key with PBKDF2-SHA256 over a stored salt, 100k iterations |
| Cipher | AES-256-GCM, random 96-bit IV per message, 128-bit tag appended |
| Transport | the existing HTTP POST/GET bodies carry base64 ciphertext; headers stay cleartext (they carry no file names) |
| Browser side | WebCrypto (`crypto.subtle.importKey` / `encrypt` / `decrypt`) - available in the watch's WebView-equivalent browser and in any desktop browser |
| Server side | `@kit.CryptoArchitectureKit` `cryptoFramework.createSymKeyGenerator('AES256')` + `createCipher('AES256|GCM|NoPadding')` |
| Replay / tamper | the GCM tag covers the body; a monotonically increasing nonce prefix in each request defeats replay |
| What it does not protect | the login itself (the access code would be sent in clear on the first exchange unless a PAKE is used), and traffic analysis |

This protects file contents, file names inside bodies and command payloads from passive sniffing on the LAN. It does **not** authenticate the server to the browser (an active MITM could serve a modified page that leaks the code) - that is precisely what TLS provides and this SDK cannot.

## What cannot be encrypted: FTP

FTP clients are third-party (Windows Explorer, FileZilla, phones). They speak plain FTP or FTPS; there is no way to teach them a custom cipher. Since FTPS is impossible, the FTP service stays plaintext. The realistic options are:

1. keep FTP for convenience and treat it as LAN-only (current state, random one-shot credentials reduce but do not remove the exposure);
2. drop FTP and keep only the (optionally encrypted) web UI;
3. keep FTP but restrict it to a bound interface / localhost-only and use the web UI for anything sensitive.

## Recommendation

Implement the AES-GCM layer for the web UI as an opt-in "加密传输" switch, and document that FTP is plaintext by nature. That is the most encryption this hardware and SDK allow, and it is honest about what it does and does not buy.

## Status

**Implemented: the encrypted channel on the watch side.**

`services/SecretBox.ets` derives an AES-256 key from the access code with PBKDF2-SHA256 (10000 iterations, salt `watch-files-v1`) and `HttpServer` serves `POST /enc`: a JSON envelope `{iv,tag,data}`, base64, whose plaintext is a command (`ping`, `list`, `download` up to 512 KB). The CSRF token travels inside the ciphertext.

Verified end-to-end against the watch from a desktop client (PowerShell: `Rfc2898DeriveBytes` + `AesGcm`):

```
ping  -> {"ok":true,"echo":"pong"}
list  -> {"ok":true,"p":"/","entries":[{"name":"readme.txt",...}, ...]}
```

**Blocked: the browser side.** `crypto.subtle` exists only in a *secure context*; this page is served over plain HTTP from the watch's IP, so the browser does not expose WebCrypto at all (`crypto.getRandomValues` still works, `crypto.subtle` does not). The page's `加密` button therefore reports the limitation instead of failing silently.

Hand-rolling AES-GCM in JavaScript was considered and rejected: a subtly wrong GHASH yields a tag check that never fails, which is worse than no encryption, and this is a file server. The two honest ways forward are

1. ship a vetted JS crypto library (e.g. a reviewable AES-GCM build) inside the page, or
2. keep the encrypted channel for native/desktop clients, where the platform's own crypto is available.

Both the TLS dead end and the secure-context rule point the same way: without TLS the browser is structurally unable to do strong crypto on this origin.

## TLS attempt, in detail

The SDK exposes `constructTLSSocketServerInstance()`, and it starts: `TLS listening on 8443`, a TCP connect from the desktop succeeds, `getCertificate` is available. The handshake then fails with an error object that carries neither code nor message, before the `connect` callback fires.

Tried: self-signed RSA-2048/SHA-256 with SAN, key as PKCS#8 in a `PRIVATE KEY` envelope; `secureOptions` in both the flat (`cert: string`) and documented (`cert: [string]`, `ca`, `protocols: TLSv12`) forms. All attempts fail the same way.

Note on the d.ts: both `TCPSocketServer` and `TLSSocketServer` declare `on('connect', Callback<void>)`, yet the TCP server in this app demonstrably receives a connection object at runtime. So the declaration alone does not prove the TLS server lacks a data path - the failure is at the TLS layer, not in the callback typing.
