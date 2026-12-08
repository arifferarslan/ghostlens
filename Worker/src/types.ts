/**
 * Ghostlens pilot erişim Worker'ı — ortak tipler.
 *
 * Yetkili durum Durable Object depolamasındadır (bkz. README):
 *   token:<sha256>       → TokenRecord
 *   token-id:<id>        → <sha256>            (id → hash dizini)
 *   seen:<sha256>        → ISO-8601 son kullanım damgası
 *   nonce:<değer>        → NonceRecord + expires_at
 *
 * KV (`PILOT_ACCESS`) aynı token/token-id anahtarlarının yedek kopyasıdır ve
 * güvenlik kararlarında okunmaz. Eski sürümden kalan kayıtlar ilk erişimde
 * DO'ya taşınır. Açık token hiçbir yere yazılmaz; yalnızca oluşturma yanıtında
 * döner.
 */

export interface Env {
  /** Pilot kayıtları ve son kullanım damgaları için KV namespace'i. */
  PILOT_ACCESS: KVNamespace;
  /** Güvenlik durumunu sıraya sokan tek Durable Object örneği. */
  PILOT_COORDINATOR: DurableObjectNamespace;
  /** Yönetim uçları için Bearer token (wrangler secret). */
  ADMIN_TOKEN?: string;
  /** Erişim belgesini imzalayan Ed25519 PKCS#8 anahtarı, base64 (wrangler secret). */
  SIGNING_KEY?: string;
  /** `/download` adresinin en son paketini verdiği ortak build kimliği. */
  DOWNLOAD_BUILD_ID?: string;
  /** Sağlık yanıtında görünen sürüm. */
  PILOT_VERSION?: string;
  /**
   * Nonce ömrü (saniye). Varsayılan 120; yalnızca testlerde kısaltmak için
   * kullanılır, üst sınır 3600.
   */
  PILOT_NONCE_TTL_SECONDS?: string;
  /** Geri bildirimleri GitHub Issue olarak açmak için Fine-Grained PAT (wrangler secret). */
  GITHUB_TOKEN?: string;
  /** Geri bildirim hedef reposu (`sahip/repo`). */
  GITHUB_REPO?: string;
  /** İsteğe bağlı Slack Incoming Webhook adresi (wrangler secret). */
  SLACK_WEBHOOK_URL?: string;
  /** İsteğe bağlı: `"true"` ise geri bildirimde imzalı erişim belgesi zorunludur. */
  FEEDBACK_REQUIRE_AUTH?: string;
  /** İsteğe bağlı: geri bildirim doğrulaması için Ed25519 açık anahtarı. */
  FEEDBACK_SIGNING_PUBLIC_KEY?: string;
  /** Testler için GitHub API tabanı. */
  GITHUB_API_BASE?: string;
}

export interface TokenRecord {
  id: string;
  status: "active" | "revoked";
  created_at: string;
  expires_at?: string;
  device_pubkey?: string;
  device_fingerprint?: string;
  bound_at?: string;
  /**
   * Token'ı yalnız bu pilot build kimliğine bağlar (ör. `pilot-1`). Doluysa
   * `/v1/verify` farklı ya da eksik `build_id` ile belge vermez. Boşsa kısıt yok.
   */
  build_id?: string;
  /**
   * @deprecated Eski kayıtlarla uyumluluk için okunur. Yeni damgalar
   * `seen:<sha256>` anahtarındadır; doğrulama bu alanı artık yazmaz.
   */
  last_seen_at?: string;
  revoked_at?: string;
  note?: string;
}

export interface NonceRecord {
  token_hash: string;
  device_pubkey: string;
}

export interface AccessDocument {
  sub: string;
  device_fingerprint: string;
  build_id?: string;
  issued_at: string;
  expires_at: string;
}

export type EffectiveStatus = "active" | "expired" | "revoked";
