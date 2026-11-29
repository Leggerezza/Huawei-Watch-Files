import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * Key material and AES-256-GCM for the encrypted channel (protocol v2).
 *
 * Everything here is composition of platform primitives - PBKDF2, HKDF, AES-GCM
 * and the CSPRNG - never hand-written cryptography.
 *
 * v2 changes over the first cut, each for a stated reason:
 *  - a fresh 16-byte salt per session (a fixed salt lets an attacker precompute
 *    against a code that is shown on a watch screen);
 *  - PBKDF2 at 150k iterations instead of 10k (a 32-bit code needs the cost);
 *  - request and response keys derived separately with HKDF, so a captured
 *    request cannot be replayed as a response;
 *  - caller-supplied 12-byte nonces (one per message) instead of a per-cipher
 *    nonce that could repeat under the same key.
 */
export const ITERATIONS: number = 150000;
export const SALT_BYTES: number = 16;
export const NONCE_BYTES: number = 12;
export const TAG_BYTES: number = 16;

function b64(bytes: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(bytes);
}

function unb64(text: string): Uint8Array {
  return new util.Base64Helper().decodeSync(text);
}

export { b64 as toBase64, unb64 as fromBase64 };

/** One AES-256-GCM key, already derived. */
export class GcmKey {
  private key: cryptoFramework.SymKey | null = null;

  async fromPassword(password: string, salt: Uint8Array): Promise<boolean> {
    try {
      const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
      const spec: cryptoFramework.PBKDF2Spec = {
        algName: 'PBKDF2',
        password: password,
        salt: salt,
        iterations: ITERATIONS,
        keySize: 32
      };
      const secret: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
      const gen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      this.key = await gen.convertKey({ data: secret.data });
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'pbkdf2 failed %{public}s', `${err.message}`);
      return false;
    }
  }

  /** HKDF-SHA256 expansion of an existing key into a labelled sub-key. */
  async deriveLabel(ikm: GcmKey, label: string): Promise<boolean> {
    const raw: Uint8Array | null = ikm.raw();
    if (raw === null) {
      return false;
    }
    try {
      const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('HKDF|SHA256|EXTRACT_AND_EXPAND');
      const spec: cryptoFramework.HKDFSpec = {
        algName: 'HKDF',
        key: raw,
        salt: new Uint8Array(0),
        info: new Uint8Array(new util.TextEncoder().encodeInto(label)),
        keySize: 32
      };
      const out: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
      const gen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES256');
      this.key = await gen.convertKey({ data: out.data });
      return true;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'hkdf failed %{public}s', `${err.message}`);
      return false;
    }
  }

  /**
   * Raw key bytes. cryptoFramework has no export API for symmetric keys, so the
   * PBKDF2 output is kept alongside the SymKey for HKDF input.
   */
  raw(): Uint8Array | null {
    return this.rawBytes;
  }

  rawBytes: Uint8Array | null = null;

  /** Encrypts; returns ciphertext concatenated with the 16-byte tag. */
  async encrypt(plain: Uint8Array, nonce: Uint8Array): Promise<Uint8Array | null> {
    const key: cryptoFramework.SymKey | null = this.key;
    if (key === null) {
      return null;
    }
    try {
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const params: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: nonce },
        aad: { data: new Uint8Array(0) },
        authTag: { data: new Uint8Array(TAG_BYTES) }
      };
      await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, params);
      const out: cryptoFramework.DataBlob = await cipher.doFinal({ data: plain });
      return out.data;
    } catch (e) {
      const err: BusinessError = e as BusinessError;
      hilog.warn(0x0100, 'WatchCrypt', 'encrypt failed %{public}s', `${err.message}`);
      return null;
    }
  }

  /** Decrypts ct||tag; null means the tag did not verify. */
  async decrypt(payload: Uint8Array, nonce: Uint8Array): Promise<Uint8Array | null> {
    const key: cryptoFramework.SymKey | null = this.key;
    if (key === null || payload.length <= TAG_BYTES) {
      return null;
    }
    try {
      const body: Uint8Array = payload.slice(0, payload.length - TAG_BYTES);
      const tag: Uint8Array = payload.slice(payload.length - TAG_BYTES);
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|PKCS7');
      const params: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: nonce },
        aad: { data: new Uint8Array(0) },
        authTag: { data: tag }
      };
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, params);
      const out: cryptoFramework.DataBlob = await cipher.doFinal({ data: body });
      return out.data;
    } catch (e) {
      // A failed tag is the expected outcome for tampering; do not log loudly.
      return null;
    }
  }
}

/** PBKDF2 result that also keeps its bytes, so HKDF can expand from it. */
export async function deriveMaster(password: string, salt: Uint8Array): Promise<GcmKey | null> {
  const master: GcmKey = new GcmKey();
  if (!(await master.fromPassword(password, salt))) {
    return null;
  }
  try {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: password,
      salt: salt,
      iterations: ITERATIONS,
      keySize: 32
    };
    const secret: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
    master.rawBytes = secret.data;
    return master;
  } catch (e) {
    return null;
  }
}

export function randomBytes(count: number): Uint8Array {
  const rand: cryptoFramework.Random = cryptoFramework.createRandom();
  const out: cryptoFramework.DataBlob = rand.generateRandomSync(count);
  return out.data;
}

export function textToBytes(text: string): Uint8Array {
  return new Uint8Array(new util.TextEncoder().encodeInto(text));
}

export function bytesToText(bytes: Uint8Array): string {
  return util.TextDecoder.create('utf-8').decodeToString(bytes);
}
