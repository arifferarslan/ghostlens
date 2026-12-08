import { DurableObject } from "cloudflare:workers";
import {
  deviceFingerprint,
  randomValue,
  verifyDeviceSignature,
} from "./crypto";
import {
  getTokenByHash,
  lastSeenKey,
  NONCE_PREFIX,
  nonceKey,
  saveToken,
  tokenIdKey,
  tokenKey,
  updateToken,
} from "./store";
import type { Env, NonceRecord, TokenRecord } from "./types";
import { effectiveStatus, nowIso } from "./util";

/**
 * Yetkili güvenlik durumu Durable Object depolamasında tutulur: token
 * kayıtları, id → hash dizini, son kullanım damgaları ve nonce'lar. KV artık
 * yalnızca yedek/panel için tutulan bir kopyadır; güvenlik kararları hiçbir
 * zaman KV'den okunmaz. KV'nin yazma sonrası güncel okuma garantisi olmadığı
 * için bu ayrım eski bir kaydın cihaz bağını değiştirmesini ya da iptalden
 * sonra belge verilmesini engeller.
 *
 * DO depolamasındaki anahtarlar:
 *   token:<sha256>     → TokenRecord
 *   token-id:<id>      → <sha256>
 *   seen:<sha256>      → ISO-8601 son kullanım damgası
 *   nonce:<değer>      → NonceRecord + expires_at
 *
 * Eski sürümden kalan token'lar ilk erişimde KV kopyasından DO'ya alınır;
 * bir kez alındıktan sonra KV'ye tekrar bakılmaz.
 */
export const COORDINATOR_NAME = "pilot";
export const DEFAULT_NONCE_TTL_SECONDS = 120;
const MAX_NONCE_TTL_SECONDS = 60 * 60;
const encoder = new TextEncoder();

interface StoredNonce extends NonceRecord {
  /** Unix epoch, milisaniye. DO depolamasında TTL yok; süre elle denetlenir. */
  expires_at: number;
}

export type EnrollError =
  | "invalid_token"
  | "token_revoked"
  | "token_expired"
  | "device_already_bound";

export type ChallengeError =
  | "invalid_token"
  | "token_revoked"
  | "token_expired"
  | "device_not_enrolled"
  | "device_mismatch";

export type PrepareError =
  | "nonce_not_found"
  | "invalid_signature"
  | "invalid_token"
  | "token_revoked"
  | "token_expired"
  | "device_mismatch"
  | "build_mismatch";

export type ConsumeError =
  | "nonce_not_found"
  | "invalid_token"
  | "token_revoked"
  | "token_expired"
  | "device_mismatch"
  | "build_mismatch";

export type TokenAdminError = "token_not_found";

export type EnrollOutcome =
  | {
      ok: true;
      already_bound: boolean;
      token_id: string;
      device_fingerprint: string;
      bound_at: string | null;
    }
  | { ok: false; error: EnrollError };

export type ChallengeOutcome =
  | { ok: true; nonce: string; expires_in: number }
  | { ok: false; error: ChallengeError };

export type PrepareOutcome =
  | {
      ok: true;
      token_hash: string;
      token_id: string;
      device_fingerprint: string;
    }
  | { ok: false; error: PrepareError };

export type ConsumeOutcome =
  | { ok: true }
  | { ok: false; error: ConsumeError };

export type RevokeOutcome =
  | {
      ok: true;
      status: "revoked";
      revoked_at: string | null;
      already_revoked: boolean;
    }
  | { ok: false; error: TokenAdminError };

export type ResetOutcome =
  | { ok: true; status: string; reset_at: string }
  | { ok: false; error: TokenAdminError };

/** Yönetim listesinin DO'daki yetkili görünümü. */
export interface TokenSnapshotEntry {
  hash: string;
  record: TokenRecord;
  last_seen_at: string | null;
}

/** Worker'ın RPC üzerinden çağırdığı yüzey. */
export interface PilotCoordinatorRpc {
  createToken(hash: string, record: TokenRecord): Promise<void>;
  enroll(
    tokenHash: string,
    pubkey: string,
    fingerprint: string,
  ): Promise<EnrollOutcome>;
  challenge(tokenHash: string, pubkey: string): Promise<ChallengeOutcome>;
  prepareVerify(
    nonce: string,
    signature: string,
    buildId?: string,
  ): Promise<PrepareOutcome>;
  consumeNonce(
    nonce: string,
    tokenHash: string,
    buildId?: string,
  ): Promise<ConsumeOutcome>;
  revokeToken(id: string): Promise<RevokeOutcome>;
  resetDevice(id: string): Promise<ResetOutcome>;
  snapshot(): Promise<TokenSnapshotEntry[]>;
}

function nonceTtlSeconds(env: Env): number {
  const raw = Number(env.PILOT_NONCE_TTL_SECONDS);
  if (!Number.isFinite(raw) || raw <= 0) return DEFAULT_NONCE_TTL_SECONDS;
  return Math.min(Math.floor(raw), MAX_NONCE_TTL_SECONDS);
}

export class PilotCoordinator extends DurableObject<Env> {
  /**
   * Token kaydını yetkili DO depolamasından okur. Kayıt yoksa eski sürümden
   * kalan KV kopyasını bir kez DO'ya taşır. KV'ye yalnızca kayıt hiç
   * görülmemişken bakılır; DO'da kayıt varken KV'nin bayat kopyası kullanılmaz.
   */
  private async loadToken(hash: string): Promise<TokenRecord | null> {
    const stored = await this.ctx.storage.get<TokenRecord>(tokenKey(hash));
    if (stored) return stored;

    const kv = this.env.PILOT_ACCESS;
    if (!kv) return null;

    const legacy = await getTokenByHash(kv, hash);
    if (!legacy) return null;

    await this.ctx.storage.transaction(async (txn) => {
      await txn.put(tokenKey(hash), legacy);
      await txn.put(tokenIdKey(legacy.id), hash);
    });
    return legacy;
  }

  /** id → hash dizinini DO'dan, yoksa (eski kayıt) KV'den bulur. */
  private async findById(
    id: string,
  ): Promise<{ hash: string; record: TokenRecord } | null> {
    const storedHash = await this.ctx.storage.get<string>(tokenIdKey(id));
    const hash =
      storedHash ??
      (this.env.PILOT_ACCESS
        ? await this.env.PILOT_ACCESS.get(tokenIdKey(id))
        : null);
    if (!hash) return null;

    if (!storedHash) {
      await this.ctx.storage.put(tokenIdKey(id), hash);
    }

    const record = await this.loadToken(hash);
    return record ? { hash, record } : null;
  }

  /**
   * KV'deki yedek kopyayı günceller. Güvenlik kararı DO'da çoktan verildiği
   * için kopya yazımı başarısız olsa da işlem geri alınmaz: aynı anahtara kısa
   * sürede art arda yazmak KV yazma sınırına takılabilir.
   */
  private async mirrorToken(
    hash: string,
    record: TokenRecord,
    create = false,
  ): Promise<void> {
    if (!this.env.PILOT_ACCESS) return;
    try {
      if (create) {
        await saveToken(this.env.PILOT_ACCESS, hash, record);
      } else {
        await updateToken(this.env.PILOT_ACCESS, hash, record);
      }
    } catch (error) {
      console.error("KV kopyası güncellenemedi; yetkili kayıt DO'da", error);
    }
  }

  /**
   * Nonce temizliği alarmını en erken süre sonuna göre ayarlar. Alarm yalnızca
   * öne alınır; daha geç bir nonce için var olan alarm ertelenmez.
   */
  private async scheduleNonceCleanup(expiresAt: number): Promise<void> {
    const existing = await this.ctx.storage.getAlarm();
    if (existing === null || expiresAt < existing) {
      await this.ctx.storage.setAlarm(expiresAt);
    }
  }

  /**
   * Süresi dolmuş nonce'ları siler. `alarm()` tarafından çağrılır; bakım ve
   * testler için doğrudan da kullanılabilir. Kalan nonce varsa bir sonraki
   * alarmı kurar, yoksa alarmı kaldırır. Böylece kullanılmadan bırakılan
   * (terk edilen) challenge'lar depolamada birikmez.
   */
  async purgeExpiredNonces(now = Date.now()): Promise<number> {
    const nonces = await this.ctx.storage.list<StoredNonce>({
      prefix: NONCE_PREFIX,
    });
    const expired: string[] = [];
    let nextExpiry: number | null = null;
    for (const [key, nonce] of nonces) {
      const expiresAt = nonce?.expires_at;
      if (typeof expiresAt !== "number" || expiresAt <= now) {
        expired.push(key);
      } else if (nextExpiry === null || expiresAt < nextExpiry) {
        nextExpiry = expiresAt;
      }
    }

    if (expired.length > 0) {
      await this.ctx.storage.delete(expired);
    }
    if (nextExpiry !== null) {
      // Kalan en erken süre sonuna göre kur; alarm işleyicisi çalışırken
      // mevcut alarm sorgusuna güvenmek yerine doğrudan yaz.
      await this.ctx.storage.setAlarm(nextExpiry);
    } else {
      await this.ctx.storage.deleteAlarm();
    }
    return expired.length;
  }

  /** Süresi dolmuş nonce'ları temizleyen alarm işleyicisi. */
  async alarm(): Promise<void> {
    const removed = await this.purgeExpiredNonces();
    if (removed > 0) {
      console.log(`Süresi dolmuş ${removed} nonce silindi`);
    }
  }

  /** Yeni token'ı yetkili DO depolamasına yazar, sonra KV kopyasını oluşturur. */
  async createToken(hash: string, record: TokenRecord): Promise<void> {
    await this.ctx.blockConcurrencyWhile(async () => {
      await this.ctx.storage.transaction(async (txn) => {
        await txn.put(tokenKey(hash), record);
        await txn.put(tokenIdKey(record.id), hash);
      });
      // Kopya da sıra içinde yazılır; araya giren bir kayıt güncellemesi
      // KV'de eski kayıtla ezilmesin.
      await this.mirrorToken(hash, record, true);
    });
  }

  /**
   * İlk cihaz bağlamayı koşullu ve atomik yapar: aynı token'a eşzamanlı iki
   * kayıt gelirse yalnız biri bağlanır, diğeri `device_already_bound` alır.
   */
  async enroll(
    tokenHash: string,
    pubkey: string,
    fingerprint: string,
  ): Promise<EnrollOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const record = await this.loadToken(tokenHash);
      if (!record) return { ok: false, error: "invalid_token" } as const;

      const status = effectiveStatus(record);
      if (status === "revoked") {
        return { ok: false, error: "token_revoked" } as const;
      }
      if (status === "expired") {
        return { ok: false, error: "token_expired" } as const;
      }

      if (record.device_pubkey && record.device_pubkey !== pubkey) {
        return { ok: false, error: "device_already_bound" } as const;
      }

      if (record.device_pubkey === pubkey) {
        return {
          ok: true,
          already_bound: true,
          token_id: record.id,
          device_fingerprint: record.device_fingerprint ?? fingerprint,
          bound_at: record.bound_at ?? null,
        } as const;
      }

      const boundAt = nowIso();
      const updated: TokenRecord = {
        ...record,
        device_pubkey: pubkey,
        device_fingerprint: fingerprint,
        bound_at: boundAt,
      };
      await this.ctx.storage.put(tokenKey(tokenHash), updated);
      await this.mirrorToken(tokenHash, updated);

      return {
        ok: true,
        already_bound: false,
        token_id: record.id,
        device_fingerprint: fingerprint,
        bound_at: boundAt,
      } as const;
    });
  }

  async challenge(
    tokenHash: string,
    pubkey: string,
  ): Promise<ChallengeOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const record = await this.loadToken(tokenHash);
      if (!record) return { ok: false, error: "invalid_token" } as const;

      const status = effectiveStatus(record);
      if (status === "revoked") {
        return { ok: false, error: "token_revoked" } as const;
      }
      if (status === "expired") {
        return { ok: false, error: "token_expired" } as const;
      }

      if (!record.device_pubkey) {
        return { ok: false, error: "device_not_enrolled" } as const;
      }
      if (record.device_pubkey !== pubkey) {
        return { ok: false, error: "device_mismatch" } as const;
      }

      const ttlSeconds = nonceTtlSeconds(this.env);
      const nonce = randomValue("", 32);
      const stored: StoredNonce = {
        token_hash: tokenHash,
        device_pubkey: pubkey,
        expires_at: Date.now() + ttlSeconds * 1000,
      };
      await this.ctx.storage.put(nonceKey(nonce), stored);
      await this.scheduleNonceCleanup(stored.expires_at);

      return { ok: true, nonce, expires_in: ttlSeconds } as const;
    });
  }

  /**
   * İmzayı ve token durumunu doğrular ama nonce'u tüketmez. Belge imzalaması
   * başarısız olursa istemci aynı nonce ile yeniden deneyebilir.
   */
  async prepareVerify(
    nonce: string,
    signature: string,
    buildId?: string,
  ): Promise<PrepareOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const stored = await this.ctx.storage.get<StoredNonce>(nonceKey(nonce));
      if (!stored) return { ok: false, error: "nonce_not_found" } as const;
      if (stored.expires_at <= Date.now()) {
        await this.ctx.storage.delete(nonceKey(nonce));
        return { ok: false, error: "nonce_not_found" } as const;
      }

      const validSignature = await verifyDeviceSignature(
        stored.device_pubkey,
        encoder.encode(nonce),
        signature,
      );
      if (!validSignature) {
        return { ok: false, error: "invalid_signature" } as const;
      }

      const record = await this.loadToken(stored.token_hash);
      if (!record) return { ok: false, error: "invalid_token" } as const;

      const status = effectiveStatus(record);
      if (status === "revoked") {
        return { ok: false, error: "token_revoked" } as const;
      }
      if (status === "expired") {
        return { ok: false, error: "token_expired" } as const;
      }

      if (
        !record.device_pubkey ||
        record.device_pubkey !== stored.device_pubkey
      ) {
        return { ok: false, error: "device_mismatch" } as const;
      }

      // Token bir pilot build kimliğine bağlıysa başka build belge alamaz.
      if (record.build_id && record.build_id !== buildId) {
        return { ok: false, error: "build_mismatch" } as const;
      }

      return {
        ok: true,
        token_hash: stored.token_hash,
        token_id: record.id,
        device_fingerprint:
          record.device_fingerprint ??
          (await deviceFingerprint(stored.device_pubkey)),
      } as const;
    });
  }

  /**
   * Nonce'u tek işlemde tüketir ve token durumunu aynı işlemde yeniden
   * doğrular. Böylece `prepareVerify` ile tüketim arasında gerçekleşen bir
   * iptal ya da cihaz sıfırlama belge verilmesine yol açamaz: iptal önce
   * tamamlanırsa tüketim reddedilir, tüketim önce tamamlanırsa iptal sonraki
   * istekleri etkiler.
   *
   * Son kullanım damgası ayrı `seen:<hash>` anahtarına yazılır; token kaydı
   * yeniden yazılmaz.
   */
  async consumeNonce(
    nonce: string,
    tokenHash: string,
    buildId?: string,
  ): Promise<ConsumeOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      // Eski token'lar için kaydı tüketimden önce DO'ya taşı.
      await this.loadToken(tokenHash);

      return this.ctx.storage.transaction(
        async (txn): Promise<ConsumeOutcome> => {
          const stored = await txn.get<StoredNonce>(nonceKey(nonce));
          if (
            !stored ||
            stored.expires_at <= Date.now() ||
            stored.token_hash !== tokenHash
          ) {
            return { ok: false, error: "nonce_not_found" };
          }

          const record = await txn.get<TokenRecord>(tokenKey(tokenHash));
          if (!record) return { ok: false, error: "invalid_token" };

          const status = effectiveStatus(record);
          if (status === "revoked") {
            await txn.delete(nonceKey(nonce));
            return { ok: false, error: "token_revoked" };
          }
          if (status === "expired") {
            await txn.delete(nonceKey(nonce));
            return { ok: false, error: "token_expired" };
          }
          if (
            !record.device_pubkey ||
            record.device_pubkey !== stored.device_pubkey
          ) {
            await txn.delete(nonceKey(nonce));
            return { ok: false, error: "device_mismatch" };
          }
          if (record.build_id && record.build_id !== buildId) {
            return { ok: false, error: "build_mismatch" };
          }

          await txn.delete(nonceKey(nonce));
          await txn.put(lastSeenKey(tokenHash), nowIso());
          return { ok: true };
        },
      );
    });
  }

  async revokeToken(id: string): Promise<RevokeOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const found = await this.findById(id);
      if (!found) return { ok: false, error: "token_not_found" } as const;

      if (effectiveStatus(found.record) === "revoked") {
        return {
          ok: true,
          status: "revoked",
          revoked_at: found.record.revoked_at ?? null,
          already_revoked: true,
        } as const;
      }

      const revokedAt = nowIso();
      const updated: TokenRecord = {
        ...found.record,
        status: "revoked",
        revoked_at: revokedAt,
      };
      await this.ctx.storage.put(tokenKey(found.hash), updated);
      await this.mirrorToken(found.hash, updated);
      return {
        ok: true,
        status: "revoked",
        revoked_at: revokedAt,
        already_revoked: false,
      } as const;
    });
  }

  async resetDevice(id: string): Promise<ResetOutcome> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const found = await this.findById(id);
      if (!found) return { ok: false, error: "token_not_found" } as const;

      const updated: TokenRecord = { ...found.record };
      delete updated.device_pubkey;
      delete updated.device_fingerprint;
      delete updated.bound_at;
      await this.ctx.storage.put(tokenKey(found.hash), updated);
      await this.mirrorToken(found.hash, updated);

      return {
        ok: true,
        status: effectiveStatus(updated),
        reset_at: nowIso(),
      } as const;
    });
  }

  /**
   * Yönetim listesi için DO'daki yetkili kayıtları ve son kullanım
   * damgalarını döndürür. Worker bunları KV kopyasıyla birleştirir; KV'de
   * kalmış eski kayıtlar böylece görünür kalır.
   */
  async snapshot(): Promise<TokenSnapshotEntry[]> {
    return this.ctx.blockConcurrencyWhile(async () => {
      const seen = await this.ctx.storage.list<string>({
        prefix: "seen:",
      });
      const records = await this.ctx.storage.list<TokenRecord>({
        prefix: "token:",
      });

      const entries: TokenSnapshotEntry[] = [];
      for (const [key, record] of records) {
        const hash = key.slice("token:".length);
        entries.push({
          hash,
          record,
          last_seen_at:
            seen.get(lastSeenKey(hash)) ?? record.last_seen_at ?? null,
        });
      }
      return entries;
    });
  }
}
