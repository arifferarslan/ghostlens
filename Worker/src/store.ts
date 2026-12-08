import type { TokenRecord } from "./types";

/**
 * Anahtar kurucuları hem yetkili Durable Object depolamasında hem KV yedek
 * kopyasında kullanılır. Aşağıdaki KV okuma/yazma yardımcıları yalnızca kopya
 * ve eski kayıtların DO'ya taşınması içindir; güvenlik kararları DO'dan verilir.
 */
export const TOKEN_PREFIX = "token:";
export const TOKEN_ID_PREFIX = "token-id:";
export const NONCE_PREFIX = "nonce:";
export const LAST_SEEN_PREFIX = "seen:";

export function tokenKey(hash: string): string {
  return `${TOKEN_PREFIX}${hash}`;
}

export function tokenIdKey(id: string): string {
  return `${TOKEN_ID_PREFIX}${id}`;
}

/**
 * Nonce anahtarı. Nonce kayıtları artık Durable Object depolamasında tutulur;
 * anahtar biçimi ortak kalsın diye burada tanımlıdır.
 */
export function nonceKey(nonce: string): string {
  return `${NONCE_PREFIX}${nonce}`;
}

export function lastSeenKey(hash: string): string {
  return `${LAST_SEEN_PREFIX}${hash}`;
}

function parseJson<T>(raw: string | null): T | null {
  if (raw === null) return null;
  try {
    return JSON.parse(raw) as T;
  } catch {
    return null;
  }
}

export async function getTokenByHash(
  kv: KVNamespace,
  hash: string,
): Promise<TokenRecord | null> {
  return parseJson<TokenRecord>(await kv.get(tokenKey(hash)));
}

export async function getTokenById(
  kv: KVNamespace,
  id: string,
): Promise<{ hash: string; record: TokenRecord } | null> {
  const hash = await kv.get(tokenIdKey(id));
  if (!hash) return null;
  const record = await getTokenByHash(kv, hash);
  return record ? { hash, record } : null;
}

/** Token kaydını ve id → hash dizinini yazar. */
export async function saveToken(
  kv: KVNamespace,
  hash: string,
  record: TokenRecord,
): Promise<void> {
  await kv.put(tokenKey(hash), JSON.stringify(record));
  await kv.put(tokenIdKey(record.id), hash);
}

/** Yalnızca token kaydını günceller (dizin değişmez). */
export async function updateToken(
  kv: KVNamespace,
  hash: string,
  record: TokenRecord,
): Promise<void> {
  await kv.put(tokenKey(hash), JSON.stringify(record));
}

/**
 * Son kullanım damgasını token kaydından AYRI tutar. Doğrulama akışı token
 * kaydını yeniden yazmadığı için eşzamanlı iptal/sıfırlama ezilmez.
 */
export async function getLastSeen(
  kv: KVNamespace,
  hash: string,
): Promise<string | null> {
  return kv.get(lastSeenKey(hash));
}

export async function putLastSeen(
  kv: KVNamespace,
  hash: string,
  at: string,
): Promise<void> {
  await kv.put(lastSeenKey(hash), at);
}

/**
 * KV kopyası okunamazsa boş liste döner. Yönetim listesi yetkili kayıtları
 * DO'dan aldığı için kopyadaki bir hata listeyi 500'e düşürmemelidir.
 */
export async function listTokensSafely(
  kv: KVNamespace,
): Promise<Array<{ hash: string; record: TokenRecord }>> {
  try {
    return await listTokens(kv);
  } catch (error) {
    console.error(
      "KV token listesi okunamadı; yalnızca DO kayıtları kullanılacak",
      error,
    );
    return [];
  }
}

/** KV'deki son kullanım kopyası okunamazsa `null` döner. */
export async function getLastSeenSafely(
  kv: KVNamespace,
  hash: string,
): Promise<string | null> {
  try {
    return await getLastSeen(kv, hash);
  } catch (error) {
    console.error(
      "KV son kullanım damgası okunamadı; DO damgası kullanılacak",
      error,
    );
    return null;
  }
}

/** Token kayıtlarını KV listesi üzerinden sayfalayarak okur. */
export async function listTokens(
  kv: KVNamespace,
): Promise<Array<{ hash: string; record: TokenRecord }>> {
  const tokens: Array<{ hash: string; record: TokenRecord }> = [];
  let cursor: string | undefined;
  do {
    const page = await kv.list({ prefix: TOKEN_PREFIX, cursor });
    for (const key of page.keys) {
      const hash = key.name.slice(TOKEN_PREFIX.length);
      const record = await getTokenByHash(kv, hash);
      if (record) tokens.push({ hash, record });
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  return tokens;
}
