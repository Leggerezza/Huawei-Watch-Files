import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * AES-256-GCM for the web UI channel.
 *
 * The key is derived from the one-time access code with PBKDF2-SHA256 over a
 * fixed salt. That is not a substitute for TLS - an active attacker who can
 * serve a modified page can learn the code - but it does keep file names and
 * contents unreadable to anyone passively sniffing the LAN, which is the threat
 * a plaintext HTTP server on a watch actually faces.
 *
 * Wire format of one message: { iv, tag, data } all base64. GCM authenticates
 * the ciphertext; the pair (iv, tag) travels with it.
 */
const SALT: string = 'watch-files-v1';
const ITERATIONS: number = 10000;
const TAG_BYTES: number = 16;
const IV_BYTES: number = 12;

export class Envelope {
  iv: string = '';
  tag: string = '';
  data: string = '';
}

function toBase64(bytes: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(bytes);
}

function fromBase64(text: string): Uint8Array {
  return new util.Base64Helper().decodeSync(text);
}

function concat(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out: Uint8Array = new Uint8Array(a.length + b.length);
  out.set(a, 0);
  out.set(b, a.length);
  return out;
}

export class SecretBox {
  private key: cryptoFramework.SymKey | null = null;

  /** Derives the AES key from the access code shown on the watch. */
  async derive(code: string): Promise<boolean> {
    try {
      const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
      const spec: cryptoFramework.PBKDF2Spec = {
        algName: 'PBKDF2',
        password: code,
        salt: new Uint8Array(new util.TextEncoder().encodeInto(SALT)),
        iterations: ITERATIONS,
        keySize: 32
      };
      const secret: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
      const gen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      this.key = await gen.convertKey({ data: secret.data });
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'derive failed %{public}s %{public}s', `${err.code}`, `${err.message}`);
      return false;
    }
  }

  async encrypt(plain: string): Promise<Envelope | null> {
    const key: cryptoFramework.SymKey | null = this.key;
    if (key === null) {
      return null;
    }
    try {
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const rand: cryptoFramework.Random = cryptoFramework.createRandom();
      const iv: Uint8Array = (await rand.generateRandom(IV_BYTES)).data;
      const params: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: iv },
        aad: { data: new Uint8Array(0) },
        authTag: { data: new Uint8Array(TAG_BYTES) }
      };
      await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, params);
      const input: cryptoFramework.DataBlob = {
        data: new Uint8Array(new util.TextEncoder().encodeInto(plain))
      };
      const out: cryptoFramework.DataBlob = await cipher.doFinal(input);
      // GCM appends the tag to the ciphertext.
      const total: Uint8Array = out.data;
      const body: Uint8Array = total.slice(0, total.length - TAG_BYTES);
      const tag: Uint8Array = total.slice(total.length - TAG_BYTES);
      const env: Envelope = new Envelope();
      env.iv = toBase64(iv);
      env.tag = toBase64(tag);
      env.data = toBase64(body);
      return env;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'encrypt failed %{public}s %{public}s', `${err.code}`, `${err.message}`);
      return null;
    }
  }

  async decrypt(env: Envelope): Promise<string | null> {
    const key: cryptoFramework.SymKey | null = this.key;
    if (key === null) {
      return null;
    }
    try {
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const params: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: fromBase64(env.iv) },
        aad: { data: new Uint8Array(0) },
        authTag: { data: fromBase64(env.tag) }
      };
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, params);
      const input: cryptoFramework.DataBlob = { data: fromBase64(env.data) };
      const out: cryptoFramework.DataBlob = await cipher.doFinal(input);
      return util.TextDecoder.create('utf-8').decodeToString(out.data);
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'decrypt failed %{public}s %{public}s', `${err.code}`, `${err.message}`);
      return null;
    }
  }
}
