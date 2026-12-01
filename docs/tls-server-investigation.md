# TLS server on the watch: what was tried and what the platform does

This file exists so the next person does not spend another day on it. It records
the exact experiments, the exact error strings, and how to reproduce them. It is
a negative result with evidence, not an opinion.

## Environment

| Item | Value |
| --- | --- |
| Device | HUAWEI WATCH 5 (RTS-AL00) |
| System | HarmonyOS 6.1.0.125 / OpenHarmony, API 23, arm64-v8a |
| SDK | the one shipped with the workspace's DevEco Studio |
| API used | `socket.constructTLSSocketServerInstance()` + `server.listen(options)` |
| Client used | `curl` on Windows against the watch's LAN address |

## Symptom

The server accepts `listen()` and reports nothing wrong. A TCP connection
succeeds. The TLS handshake then never completes, and the server emits an `error`
event whose payload carries neither a documented code nor a message on the first
attempts. `getCertificate()` - documented to return the local certificate once
the server is up - fails even with no client connected.

## Reproduction

A probe with no application code at all. Add this file as
`entry/src/main/ets/services/TlsProbe.ets`, call `start()` from
`Index.aboutToAppear()`, build, install, and read `hilog | grep TlsProbe`.

```ts
const srv: socket.TLSSocketServer = socket.constructTLSSocketServerInstance();
const options: socket.TLSConnectOptions = {
  address: { address: '0.0.0.0', port: 8443 },
  secureOptions: {
    cert: [PEM_CERTIFICATE],   // or the bare base64 body
    ca: [PEM_CERTIFICATE],
    key: PEM_PRIVATE_KEY,      // PKCS#8
    protocols: socket.Protocol.TLSv12
  }
};
await srv.listen(options);
srv.on('error', (err) => hilog.error(0x0100, 'TlsProbe', '%{public}s', JSON.stringify(err)));
const local = await srv.getCertificate();   // fails without any client
```

Then from a PC: `curl -k --tlsv1.2 --tls-max 1.2 https://<watch-ip>:8443/`.

## Results

Six certificate configurations were tried. Every one fails the same way, and the
failure happens **at listen time, before any client connects**:

| # | Certificate | Cert encoding | Key encoding | Result |
| --- | --- | --- | --- | --- |
| 1 | RSA-2048/SHA-256, SAN + keyUsage + EKU serverAuth | PEM | PEM (PKCS#8) | exit as below |
| 2 | same | bare base64 | PEM | same |
| 3 | same | bare base64 | bare base64 | same |
| 4 | same | PEM | bare base64 | same |
| 5 | ECDSA P-256/SHA-256 | PEM | PEM (PKCS#8) | same |
| 6 | ECDSA P-256/SHA-256 | PEM | bare base64 | same |

```
port=8451 listening TLSv12
port=8451 ERROR {errorNumber=-1, errorString="cert not data Length"}
port=8451 getCertificate threw {code=-1, message="No error information"}
```

A client that connects afterwards gets:

```
port=8443 ERROR {errorNumber=2303501, errorString="error:00000191:lib(0)::reason(401)"}
```

`2303501` is documented in `@ohos.net.socket.d.ts` as **`SSL is null`**.

### The documented cipher options were tried too

The one variant left unfinished above has now been run: three more listeners with
the fields the SDK example sets - `signatureAlgorithms: 'rsa_pss_rsae_sha256:ECDSA+SHA256'`
with `cipherSuite: 'AES256-SHA256'`, then `'rsa_pkcs1_sha256'` with
`'AES128-GCM-SHA256'`, then neither.

```
port=8463 listening sig= suite=
port=8463 getCert -1|No error information
port=8463 ERR {"errorNumber":-1,"errorString":"cert not data Length"}
port=8461 listening sig=rsa_pss_rsae_sha256:ECDSA+SHA256 suite=AES256-SHA256
port=8461 getCert -1|No error information
port=8461 ERR {"errorNumber":-1,"errorString":"cert not data Length"}
```

Identical failure. Nine configurations now cover RSA/ECDSA, PEM/bare base64,
key both ways, and the documented cipher/signature strings; all nine stop at the
same place with the same string. That is as far as this can be taken without a
firmware change.
## What the errors mean

- `cert not data Length` is emitted while the listener is being set up: the native
  side could not turn the supplied certificate into the buffer it expected. It is
  the same string for a valid RSA certificate and a valid ECDSA certificate, in
  PEM and in bare base64, so it is not a property of the certificate content.
- `SSL is null` on connect is the consequence: no server SSL context was ever
  built, so the handshake cannot start.

Both are therefore consistent with a missing or broken server-side TLS
implementation in this image, not with a misconfiguration that a different
certificate would fix.

## Is this expected behaviour? What the documentation says

The API is documented as usable for a server, and the official example passes
`signatureAlgorithms` and `cipherSuite` in `secureOptions`:

```ts
secureOptions: {
  cert: [cert], ca: [ca], key: key,
  protocols: socket.Protocol.TLSv12,
  signatureAlgorithms: 'rsa_pss_rsae_sha256:ECDSA+SHA256',
  cipherSuite: 'AES256-SHA256'
}
```

Sources:

- [@ohos.net.socket API reference (TLSSocketServer, listen, getCertificate)](https://github.com/actonzhuang/harmonyos_docs/blob/6a7bf0f2245c36bcd5d847503a9ec4c2f8295518/huawei_api/API%E5%8F%82%E8%80%83-%E7%B3%BB%E7%BB%9F-%E7%BD%91%E7%BB%9C-Network%20Kit%EF%BC%88%E7%BD%91%E7%BB%9C%E6%9C%8D%E5%8A%A1%EF%BC%89-ArkTS%20API-%40ohos.net.socket%20%28Socket%E8%BF%9E%E6%8E%A5%29.md)
- [TLSSocketServer listen / getCertificate in the OpenHarmony docs](https://atomgit.com/openharmony/docs/blob/OpenHarmony-5.0.3-Release/zh-cn/application-dev/reference/apis-network-kit/js-apis-socket.md)
- [Huawei developer forum: multiple TLS connections report 2303501 (SSL is null)](https://developer.huawei.com/consumer/cn/forum/topic/0202197198809920596)
- [Huawei developer forum: TLSSocket reports SSL is null](https://developer.huawei.com/consumer/cn/forum/topic/0202197197817429494)

Nothing in the documentation says a TLS **server** is unavailable on wearable
devices, and `getCertificate` is documented with error codes that presuppose a
working server. The forum answers for `2303501` are generic checklists (valid
certificate, supported TLS version, network) that this probe already satisfies.

**Conclusion: this is not documented as expected behaviour.** The most likely
explanation is a defect or a deliberately disabled server-side TLS path in this
device firmware / SDK combination, and only Huawei can confirm which. The
`signatureAlgorithms` / `cipherSuite` variant is the one experiment still
unfinished - the watch went offline before it could run - so it should be tried
first by anyone picking this up.

## Consequence for this project

- **HTTPS is impossible** on this device: the server cannot complete a handshake.
- **FTPS is impossible**: it is the same stack, and FTP clients demand real TLS.
- The application-layer AES-256-GCM channel documented in
  `encryption-options.md` is therefore the only in-app transport protection, and
  it is explicitly *not* a substitute for HTTPS: the page itself is still served
  over HTTP, so an active attacker can rewrite it.

A genuine fix would have to terminate TLS somewhere other than the watch.

