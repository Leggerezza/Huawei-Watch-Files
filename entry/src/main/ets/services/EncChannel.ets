import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  deriveMaster, GcmKey, ITERATIONS, NONCE_BYTES, SALT_BYTES, fromBase64, randomBytes,
  textToBytes, bytesToText, toBase64
} from './EncKeys';

/**
 * Protocol v2 for the encrypted channel.
 *
 * Handshake:  GET  /enc/hello            -> {sid, salt, iter, chunk}
 *             both sides derive master = PBKDF2(code, salt, 150k)
 *             kReq = HKDF(master, "watch-files/req/v2")
 *             kRes = HKDF(master, "watch-files/res/v2")
 * Request:    POST /enc/req {sid, seq, n, ct}
 * Reply:                  {seq, n, ct}
 *
 * `seq` is strictly increasing per session in each direction: a replayed frame
 * has a sequence number the server has already seen, so it is refused before any
 * decryption work happens. `n` is a fresh 12-byte nonce per frame.
 *
 * A failed tag, a bad sequence number, an unknown session or a bad `sid` all end
 * the request with a plaintext error and nothing else - there is no code path
 * that falls back to plaintext processing.
 */
const SESSION_TTL_MS: number = 10 * 60 * 1000;
const MAX_SESSIONS: number = 8;

export class HelloReply {
  sid: string = '';
  salt: string = '';
  iter: number = 0;
  chunk: number = 0;
  alg: string = 'AES256-GCM';
}

class EncSession {
  sid: string = '';
  master: GcmKey | null = null;
  kReq: GcmKey | null = null;
  kRes: GcmKey | null = null;
  lastSeq: number = 0;
  failCount: number = 0;
  usedNonces: Set<string> = new Set<string>();
  replySeq: number = 0;
  createdAt: number = 0;
}

/** Store access the channel needs; implemented by the HTTP server. */
export interface EncStoreOps {
  listJson(path: string): string;

  getJson(path: string, offset: number, length: number): string;

  putJson(path: string, name: string, offset: number, dataB64: string, last: boolean): string;

  deleteJson(path: string): string;

  renameJson(path: string, name: string): string;

  mkdirJson(path: string, name: string): string;
}

export class EncChannel {
  private code: string = '';
  private ops: EncStoreOps | null = null;
  private sessions: Map<string, EncSession> = new Map<string, EncSession>();
  chunkSize: number = 256 * 1024;

  restart(code: string, ops: EncStoreOps): void {
    this.code = code;
    this.ops = ops;
    this.sessions.clear();
  }

  /** Creates a session and derives both directions' keys. */
  async hello(): Promise<HelloReply> {
    const now: number = Date.now();
    this.sweep(now);
    if (this.sessions.size >= MAX_SESSIONS) {
      // Oldest first: a watch has no business holding many crypto sessions.
      let oldestKey: string = '';
      let oldest: number = now;
      this.sessions.forEach((s: EncSession, key: string) => {
        if (s.createdAt < oldest) {
          oldest = s.createdAt;
          oldestKey = key;
        }
      });
      this.sessions.delete(oldestKey);
    }
    const salt: Uint8Array = randomBytes(SALT_BYTES);
    const master: GcmKey | null = await deriveMaster(this.code, salt);
    if (master === null) {
      hilog.warn(0x0100, 'WatchCrypt', 'hello: key derivation failed');
      return new HelloReply();
    }
    const kReq: GcmKey = new GcmKey();
    const kRes: GcmKey = new GcmKey();
    if (!(await kReq.deriveLabel(master, 'watch-files/req/v2')) ||
      !(await kRes.deriveLabel(master, 'watch-files/res/v2'))) {
      hilog.warn(0x0100, 'WatchCrypt', 'hello: hkdf failed');
      return new HelloReply();
    }
    const sid: string = toBase64(randomBytes(8)).replace(/[+/=]/g, '');
    const s: EncSession = new EncSession();
    s.sid = sid;
    s.master = master;
    s.kReq = kReq;
    s.kRes = kRes;
    s.createdAt = now;
    this.sessions.set(sid, s);
    const reply: HelloReply = new HelloReply();
    reply.sid = sid;
    reply.salt = toBase64(salt);
    reply.iter = ITERATIONS;
    reply.chunk = this.chunkSize;
    return reply;
  }

  /**
   * Handles one encrypted request frame.
   * Returns a JSON reply string, or null when the frame must be refused.
   */
  async request(sid: string, seq: number, nonceB64: string, ctB64: string): Promise<string | null> {
    const s: EncSession | undefined = this.sessions.get(sid);
    if (s === undefined) {
      return null;
    }
    if (Date.now() - s.createdAt > SESSION_TTL_MS) {
      this.sessions.delete(sid);
      return null;
    }
    if (seq <= s.lastSeq) {
      hilog.warn(0x0100, 'WatchCrypt', 'replay refused sid=%{public}s seq=%{public}d', sid, seq);
      return null;
    }
    const kReq: GcmKey | null = s.kReq;
    const kRes: GcmKey | null = s.kRes;
    if (kReq === null || kRes === null) {
      return null;
    }
    const nonce: Uint8Array = fromBase64(nonceB64);
    if (nonce.length !== NONCE_BYTES) {
      return null;
    }
    // A repeated nonce under the same key is fatal for GCM, so it is refused
    // outright; the set is bounded by the session lifetime.
    if (s.usedNonces.has(nonceB64)) {
      hilog.warn(0x0100, 'WatchCrypt', 'nonce reuse refused sid=%{public}s', sid);
      return null;
    }
    const payload: Uint8Array = fromBase64(ctB64);
    const plain: Uint8Array | null = await kReq.decrypt(payload, nonce);
    if (plain === null) {
      // The tag did not verify. Do NOT advance lastSeq: doing so would let an
      // on-path attacker burn the legitimate client's next sequence number and
      // break the session. Instead count the failure and drop the session after
      // a few attempts, which also bounds guess attempts per handshake.
      s.failCount += 1;
      hilog.warn(0x0100, 'WatchCrypt', 'gcm rejected a frame sid=%{public}s fails=%{public}d', sid, s.failCount);
      if (s.failCount >= 5) {
        this.sessions.delete(sid);
      }
      return null;
    }
    s.usedNonces.add(nonceB64);
    s.lastSeq = seq;
    let result: string = '{"ok":false,"error":"unknown op"}';
    try {
      const text: string = bytesToText(plain);
      const op: string = jsonString(text, 'op');
      if (op === 'ping') {
        result = '{"ok":true,"echo":"pong"}';
      } else if (op === 'list') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' : this.ops.listJson(jsonString(text, 'p'));
      } else if (op === 'get') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' :
          this.ops.getJson(jsonString(text, 'p'), jsonNumber(text, 'off'), jsonNumber(text, 'len'));
      } else if (op === 'put') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' :
          this.ops.putJson(jsonString(text, 'p'), jsonString(text, 'name'), jsonNumber(text, 'off'),
            jsonString(text, 'data'), jsonBool(text, 'last'));
      } else if (op === 'delete') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' :
          this.ops.deleteJson(jsonString(text, 'p'));
      } else if (op === 'rename') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' :
          this.ops.renameJson(jsonString(text, 'p'), jsonString(text, 'name'));
      } else if (op === 'mkdir') {
        result = this.ops === null ? '{"ok":false,"error":"no store"}' :
          this.ops.mkdirJson(jsonString(text, 'p'), jsonString(text, 'name'));
      }
    } catch (e) {
      result = '{"ok":false,"error":"bad payload"}';
    }
    const replyNonce: Uint8Array = randomBytes(NONCE_BYTES);
    const replyCt: Uint8Array | null = await kRes.encrypt(textToBytes(result), replyNonce);
    if (replyCt === null) {
      return null;
    }
    s.replySeq += 1;
    return `{"seq":${s.replySeq},"n":"${toBase64(replyNonce)}","ct":"${toBase64(replyCt)}"}`;
  }

  private sweep(now: number): void {
    const dead: string[] = [];
    this.sessions.forEach((s: EncSession, key: string) => {
      if (now - s.createdAt > SESSION_TTL_MS) {
        dead.push(key);
      }
    });
    for (let i = 0; i < dead.length; i++) {
      this.sessions.delete(dead[i]);
    }
  }
}

// --- fixed-shape JSON readers: a small scanner, no RegExp result interfaces ---

function fieldStart(text: string, key: string): number {
  const needle: string = `"${key}"`;
  let at: number = text.indexOf(needle);
  if (at < 0) {
    return -1;
  }
  at = text.indexOf(':', at + needle.length);
  if (at < 0) {
    return -1;
  }
  at += 1;
  while (at < text.length && (text.charAt(at) === ' ' || text.charAt(at) === '"')) {
    at += 1;
  }
  return at;
}

export function jsonString(text: string, key: string): string {
  const start: number = fieldStart(text, key);
  if (start < 0) {
    return '';
  }
  let out: string = '';
  let i: number = start;
  while (i < text.length) {
    const ch: string = text.charAt(i);
    if (ch === '\\') {
      const next: string = text.charAt(i + 1);
      out += next === 'n' ? '\n' : next;
      i += 2;
      continue;
    }
    if (ch === '"') {
      break;
    }
    out += ch;
    i += 1;
  }
  return out;
}

export function jsonNumber(text: string, key: string): number {
  const start: number = fieldStart(text, key);
  if (start < 0) {
    return 0;
  }
  let digits: string = '';
  let i: number = start;
  while (i < text.length) {
    const ch: string = text.charAt(i);
    if ((ch >= '0' && ch <= '9') || ch === '-') {
      digits += ch;
      i += 1;
    } else {
      break;
    }
  }
  return digits.length === 0 ? 0 : Number(digits);
}

export function jsonBool(text: string, key: string): boolean {
  const start: number = fieldStart(text, key);
  if (start < 0) {
    return false;
  }
  return text.substring(start, start + 4) === 'true';
}


