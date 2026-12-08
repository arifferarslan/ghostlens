# Ghostlens pilot erişim Worker'ı (GH-20/A)

Pilot kullanıcıların cihazlarını bir token'a bağlayan, tek kullanımlık nonce ile
Ed25519 imza doğrulayan ve en fazla 24 saat geçerli, imzalı bir erişim belgesi
üreten Cloudflare Worker'ı.

Güvenlik durumunu değiştiren işlemler (kayıt, challenge, doğrulama, iptal,
cihaz sıfırlama) tek bir Durable Object örneğinde (`pilot`) sıraya sokulur ve
**yetkili kayıt DO depolamasında** tutulur. Token kayıtları, `id → hash`
dizini, son kullanım damgaları ve nonce'lar DO'dadır; güvenlik kararları KV'den
okunmaz. KV (`PILOT_ACCESS`) yalnızca yedek/panel için tutulan bir kopyadır.
KV'nin yazma sonrası güncel okuma garantisi olmadığı için bu ayrım, eski bir
kopyanın cihaz bağını değiştirmesini ya da iptalden sonra belge verilmesini
engeller. Eski sürümden kalan KV kayıtları ilk erişimde DO'ya taşınır.

Bu dilim **yalnız sunucu tarafıdır**. Swift istemcisi ve güncelleme dağıtımı
sonraki dilimde gelecek. Ağa deploy edilmez; testler Miniflare/workerd üzerinde
gerçek KV ve Durable Object semantiğiyle çalışır.

## Dosyalar

| Dosya | Görev |
|---|---|
| `src/index.ts` | Uçlar, istek doğrulama, erişim belgesi üretimi |
| `src/coordinator.ts` | `PilotCoordinator` Durable Object'i: yetkili token durumu, atomik kayıt, nonce tüketimi, iptal/sıfırlama |
| `src/crypto.ts` | SHA-256, base64url, Ed25519 anahtar normalize etme/imzalama/doğrulama |
| `src/store.ts` | KV anahtarları ve token/son kullanım okuma-yazma |
| `src/util.ts` | JSON/hata yanıtları, alan doğrulama, token durumu |
| `src/types.ts` | `Env`, `TokenRecord`, `NonceRecord`, `AccessDocument` |
| `cli/pilot-admin.mjs` | Yönetim CLI'ı (token oluştur/listele/iptal, cihaz sıfırla, sağlık) |
| `test/pilot.test.ts` | 29 Vitest testi (Miniflare + gerçek workerd KV/DO) |
| `wrangler.jsonc` | `PILOT_ACCESS` KV bağı, `PILOT_COORDINATOR` DO bağı, sürüm değişkeni |
| `../../docs/architecture/pilot-access-and-updates.puml` | Akış diyagramı |

## Gereksinimler

- Node.js 22+
- npm

## Kurulum ve test

```bash
cd Worker
npm ci
npm test          # vitest run — 29 test
npm run typecheck # tsc --noEmit
```

Testler dış ağa çıkmaz; Worker'ı esbuild ile paketleyip her testte yeni bir
Miniflare/workerd örneği ve temiz KV açar.

## Yerel çalıştırma

1. Bir Ed25519 imzalama anahtarı üretin (PKCS#8 DER, tek satır base64):

   ```bash
   openssl genpkey -algorithm ED25519 -out pilot-signing.pem
   openssl pkcs8 -topk8 -nocrypt -in pilot-signing.pem -outform DER \
     | base64 | tr -d '\n' > pilot-signing.b64
   ```

   İstemcilerin belgeyi doğrulamak için pinleyeceği açık anahtar:

   ```bash
   openssl pkey -in pilot-signing.pem -pubout -outform DER \
     | base64 | tr -d '\n'
   ```

2. `Worker/.dev.vars` oluşturun (gitignore'da; repoya girmemeli):

   ```dotenv
   ADMIN_TOKEN=dev-admin-token
   SIGNING_KEY=<pilot-signing.b64 içeriği>
   ```

3. Worker'ı yerelde başlatın:

   ```bash
   npx wrangler dev --local --port 8787
   ```

   Yerel modda KV simüle edilir; Cloudflare hesabı ya da gerçek namespace
   kimliği gerekmez. `PILOT_VERSION` `wrangler.jsonc` içindeki `vars`'dan gelir.

4. CLI'ı aynı Worker'a yönlendirin:

   ```bash
   export PILOT_URL=http://127.0.0.1:8787
   export PILOT_ADMIN_TOKEN=dev-admin-token

   node cli/pilot-admin.mjs --help
   node cli/pilot-admin.mjs health
   node cli/pilot-admin.mjs token create --note "Yerel test"
   node cli/pilot-admin.mjs token create --note "Ali" --build-id pilot-1   # token yalnız pilot-1 build'ine bağlı
   node cli/pilot-admin.mjs token list
   node cli/pilot-admin.mjs token revoke tok_...
   node cli/pilot-admin.mjs device reset tok_...
   ```

`token create` açık token'ı **yalnızca** yanıtta döndürür ve stderr'e bir uyarı
yazar. JSON çıktısını dosyaya yönlendirirken token'ın orada kaldığını unutmayın.

## KV ve Durable Object şeması

Durable Object (`PILOT_COORDINATOR`, tek örnek: `pilot`) — **yetkili durum**:

| Anahtar | Değer | Ömür |
|---|---|---|
| `token:<sha256(token)>` | `TokenRecord` (aşağıda) | Kalıcı |
| `token-id:<id>` | `<sha256(token)>` | Kalıcı |
| `seen:<sha256(token)>` | ISO-8601 son kullanım damgası | Kalıcı |
| `nonce:<nonce>` | `{"token_hash":"<sha256>","device_pubkey":"<SPKI base64url>","expires_at":<ms>}` | 120 sn (okuma/tüketim ve alarm temizliğiyle denetlenir) |

KV (`PILOT_ACCESS`) — yalnızca **yedek kopya**, güvenlik kararlarında okunmaz:

| Anahtar | Değer | TTL |
|---|---|---|
| `token:<sha256(token)>` | `TokenRecord` kopyası | Yok (token `expires_at` taşır) |
| `token-id:<id>` | `<sha256(token)>` | Yok |

- Kopya yazımı en iyi çabadır: aynı anahtara kısa sürede art arda yazmak KV
  yazma sınırına takılabilir. Yazma başarısız olursa işlem geri alınmaz, çünkü
  yetkili kayıt DO'da zaten güncellenmiştir; yönetim listesi DO kayıtlarını KV
  görünümünün üzerine yazar.
- `seen:` damgaları KV'ye yazılmaz (yeniden üretilebilir ve her doğrulamada
  yazmak KV sınırını zorlardı); yedekte yalnızca token kayıtları ve id dizini
  gerekir.
- `nonce:` kayıtları DO'dadır; `PILOT_NONCE_TTL_SECONDS` ile yalnızca testlerde
  kısaltılabilir (varsayılan ve üst sınır: 120 / 3600 saniye).

`TokenRecord`:

```json
{
  "id": "tok_...",
  "status": "active",
  "created_at": "2026-11-05T12:00:00.000Z",
  "expires_at": "2026-12-05T12:00:00.000Z",
  "device_pubkey": "<Ed25519 SPKI DER, base64url>",
  "device_fingerprint": "ed25519:<sha256 hex>",
  "bound_at": "2026-11-05T12:01:00.000Z",
  "revoked_at": null,
  "note": "Ayşe — MacBook"
}
```

- `id`, `note` ve `device_fingerprint` kayıt şemasının yönetim için eklenen
  alanlarıdır; istenen çekirdek alanlar korunur.
- `token-id:<id>` dizini, `/admin/tokens/:id/...` uçlarının hash'i taramadan
  bulmasını sağlar; yetkili kopya DO'dadır.
- `status` yalnızca `active` ya da `revoked` olarak saklanır. Süresi geçmiş
  token'ın durumu okuma sırasında `expired` olarak hesaplanır.
- **Açık token hiçbir yere yazılmaz.** Yalnızca SHA-256 özeti saklanır; açık
  token yalnızca oluşturma yanıtında görünür.
- **Son kullanım damgası token kaydında değildir.** Doğrulama DO'da yalnız
  `seen:<hash>` anahtarını yazar; token kaydı yeniden yazılmadığı için
  eşzamanlı iptal veya cihaz sıfırlama ezilmez. Eski kayıtlarda kalan
  `last_seen_at` alanı yalnızca okuma uyumluluğu için kullanılır.
- Nonce'lar DO depolamasında tutulur. KV'de nonce anahtarı görünmez; süresi
  dolan nonce'lar DO alarmıyla silinir. Doğrulama hiç denenmemiş (terk edilmiş)
  challenge'lar böylece birikmez; bir sonraki doğrulama denemesi de süresi
  dolmuş kaydı temizler.
- Yönetim listesi KV kopyasını okurken hataya toleranslıdır: KV listesi ya da
  `seen:` kopyası okunamazsa yalnızca yetkili DO kayıtları döner, liste 500'e
  düşmez.

## Cihaz anahtarı biçimi

`device_pubkey` iki biçimde gönderilebilir; sunucu ikisini de doğrular ve
**SPKI DER / base64url** biçimine normalize ederek saklar:

- 32 byte ham Ed25519 açık anahtarı, base64url (CryptoKit
  `rawRepresentation` ile doğrudan uyumlu)
- DER SPKI (44 byte), base64 veya base64url

`device_fingerprint`, normalize edilmiş SPKI DER byte'larının SHA-256'sıdır:
`ed25519:<64 hex>`. İstemcinin bildirdiği parmak izine güvenilmez; sunucu
türetir.

## Uçlar

| Yöntem | Yol | Yetki | Görev |
|---|---|---|---|
| `GET` | `/v1/health` | — | Sürüm, KV erişimi, secret durumu |
| `POST` | `/v1/enroll` | Token | Cihaz açık anahtarını token'a bağlar |
| `POST` | `/v1/challenge` | Token + bağlı cihaz | 120 sn ömürlü tek kullanımlık nonce |
| `POST` | `/v1/verify` | Nonce + cihaz imzası | Nonce'u tüketir, imzalı belge döndürür |
| `POST` | `/admin/tokens` | Bearer `ADMIN_TOKEN` | Token üretir; açık token yalnız burada |
| `GET` | `/admin/tokens` | Bearer `ADMIN_TOKEN` | Hash, durum, son kullanım, cihaz durumu |
| `POST` | `/admin/tokens/:id/revoke` | Bearer `ADMIN_TOKEN` | Token'ı iptal eder |
| `POST` | `/admin/tokens/:id/reset-device` | Bearer `ADMIN_TOKEN` | Cihaz bağını siler |

Tüm yanıtlar JSON'dur ve `cache-control: no-store` taşır.

### Kayıt

```bash
curl -sS -X POST "$PILOT_URL/v1/enroll" \
  -H 'content-type: application/json' \
  -d '{"token":"glp_...","device_pubkey":"<ham ya da SPKI base64url>"}'
```

- Aynı cihazla tekrar kayıt idempotenttir (`already_bound: true`).
- Token başka cihaza bağlıysa `409 device_already_bound`.
- Token yoksa `401 invalid_token`; iptal/süre dolmuşsa `403 token_revoked` /
  `token_expired`.
- İlk bağlama koşullu ve atomiktir: aynı token'a eşzamanlı iki farklı cihaz
  kaydolursa yalnız biri `200` alır, diğeri `409` alır.

### Challenge

```bash
curl -sS -X POST "$PILOT_URL/v1/challenge" \
  -H 'content-type: application/json' \
  -d '{"token":"glp_...","device_pubkey":"<cihaz anahtarı>"}'
# → {"nonce":"...","expires_in":120}
```

### Doğrulama

Cihaz, `nonce` metninin **UTF-8 byte'larını** Ed25519 özel anahtarıyla imzalar
(CryptoKit: `privateKey.signature(for: Data(nonce.utf8))`).

```bash
curl -sS -X POST "$PILOT_URL/v1/verify" \
  -H 'content-type: application/json' \
  -d '{"nonce":"...","signature":"<base64url imza>","build_id":"pilot-42","ttl_seconds":3600}'
```

Yanıt:

```json
{
  "document": {
    "sub": "tok_...",
    "device_fingerprint": "ed25519:...",
    "build_id": "pilot-42",
    "issued_at": "2026-11-05T12:10:00.000Z",
    "expires_at": "2026-11-05T13:10:00.000Z"
  },
  "signed_payload": "<base64url(JSON.stringify(document))>",
  "signature": "<base64url Ed25519 imza>",
  "alg": "Ed25519",
  "expires_in": 3600
}
```

- İmza, `signed_payload` çözüldüğünde elde edilen byte'lar üzerindedir; istemci
  JSON'u yeniden serileştirmek zorunda değildir.
- `ttl_seconds` verilmezse 24 saat kullanılır; `1..86400` dışındaki değerler
  `400 invalid_request` ile reddedilir. Belge hiçbir zaman 24 saatten uzun
  olamaz.
- Nonce imza üretildikten sonra **atomik olarak** tüketilir; tüketimle aynı
  işlemde token durumu ve cihaz bağı DO'daki yetkili kayıttan yeniden
  doğrulanır. Aynı nonce ile eşzamanlı iki istek gelirse yalnız biri belge
  alır; diğeri `401 nonce_not_found` alır. İmza hazırlandıktan sonra araya
  giren iptal/sıfırlama da `403 token_revoked` / `403 device_mismatch` ile
  reddedilir; belge verilmez. Yanlış imza ya da belge imzalama hatası nonce'u
  tüketmez; doğru imzayla yeniden denenebilir.
- `build_id` isteğe bağlıdır (en fazla 200 karakter) ve belgeye eklenir. Token `build_id` ile oluşturulduysa
  (`POST /admin/tokens {"build_id":"pilot-1"}` ya da CLI `--build-id`), doğrulamadaki `build_id` birebir eşleşmezse
  veya eksikse Worker `403 build_mismatch` döner ve belge vermez. Bağsız token için kısıt yoktur.

### Yönetim

```bash
# Oluştur — açık token yalnız bu yanıtta
curl -sS -X POST "$PILOT_URL/admin/tokens" \
  -H "authorization: Bearer $PILOT_ADMIN_TOKEN" \
  -H 'content-type: application/json' \
  -d '{"note":"Pilot kullanıcı","ttl_seconds":2592000}'

# Listele — token_hash, status, bound_at, last_seen_at, device_bound
curl -sS "$PILOT_URL/admin/tokens" \
  -H "authorization: Bearer $PILOT_ADMIN_TOKEN"

# İptal et
curl -sS -X POST "$PILOT_URL/admin/tokens/tok_.../revoke" \
  -H "authorization: Bearer $PILOT_ADMIN_TOKEN"

# Cihazı sıfırla; aynı token yeni cihazla yeniden kaydolabilir
curl -sS -X POST "$PILOT_URL/admin/tokens/tok_.../reset-device" \
  -H "authorization: Bearer $PILOT_ADMIN_TOKEN"
```

`POST /admin/tokens` gövdesi: `note` (≤500), `expires_at` (ISO-8601) veya
`ttl_seconds` (ikisi birlikte kullanılamaz). `expires_at` geçmişte olabilir;
böyle bir token hemen `expired` sayılır.

### Sağlık

```bash
curl -sS "$PILOT_URL/v1/health"
```

Kütük KV'ye erişilemezse `503` ve `{"status":"degraded","kv":"error"}` döner.
`admin_token_configured` / `signing_key_configured` alanları secret'ların
tanımlı olup olmadığını söyler (değerlerini sızdırmaz).

## Hata kodları

| HTTP | `error` | Anlam |
|---|---|---|
| 400 | `invalid_json`, `invalid_request`, `invalid_expires_at`, `invalid_device_pubkey` | Gövde/alan biçimi hatalı |
| 401 | `invalid_token`, `nonce_not_found`, `invalid_signature`, `unauthorized` | Kimlik/iş kanıtı geçersiz |
| 403 | `token_revoked`, `token_expired`, `device_not_enrolled`, `device_mismatch` | Token/cihaz kullanılamaz |
| 404 | `token_not_found`, `not_found` | Kayıt/uç yok |
| 405 | `method_not_allowed` | Yanlış HTTP yöntemi |
| 409 | `device_already_bound` | Token başka cihaza bağlı |
| 500 | `admin_token_not_configured`, `signing_key_missing`, `signing_key_invalid`, `internal_error` | Sunucu yapılandırması |
| 503 | `kv_unavailable` | KV işlemi başarısız (nonce tüketilemedi) |

## Deploy (insan kapısı)

Bu dilimde deploy yapılmadı ve hesap/anahtar oluşturulmadı. Yayına almak için:

1. Cloudflare hesabıyla giriş yapın: `npx wrangler login`.
2. `wrangler.jsonc` içindeki `kv_namespaces[0].id` alanı issue #20'deki sahip
   yorumunda tanımlı **mevcut** `PILOT_ACCESS` namespace kimliğine
   (`<YOUR_KV_NAMESPACE_ID>`) ayarlıdır. Yeni namespace **açmayın**
   ve `wrangler kv namespace create` çalıştırmayın; kod bu bağa `PILOT_ACCESS`
   adıyla erişir. KV yalnızca yedek kopyadır; yetkili durum DO'dadır.

3. Yönetim token'ını üretip secret olarak yükleyin:

   ```bash
   openssl rand -base64 32   # ADMIN_TOKEN değeri
   npx wrangler secret put ADMIN_TOKEN
   ```

4. `SIGNING_KEY`'i (yukarıdaki PKCS#8 DER base64) secret olarak yükleyin:

   ```bash
   npx wrangler secret put SIGNING_KEY
   ```

   Bu anahtarın özel yarısı repoya, `.dev.vars` dışına veya loglara yazılmamalı.
   Yedeklenmeli; kaybı tüm eski erişim belgelerini doğrulanamaz hale getirir.

5. `npx wrangler deploy`.
6. CLI için `PILOT_URL` ve `PILOT_ADMIN_TOKEN` ortam değişkenlerini ayarlayın,
   `node cli/pilot-admin.mjs health` ile doğrulayın.

## KV yedekleme ve kurtarma

Yetkili durum Durable Object depolamasındadır; KV yalnızca gecikmeli
yazılabilen bir kopyadır. KV'de token kayıtları ve `token-id:` dizini
yedeklenmelidir. `seen:` damgaları KV'ye yazılmaz (DO'dadır ve yeniden
üretilebilir). Nonce'lar DO'dadır ve 120 sn ömürlüdür; yedeğe gerek yoktur.
Açık token'lar hiçbir yerde tutulmadığı için yedekten **kurtarılamaz**;
kaybolursa yeni token üretilir. KV'den kurtarma ancak DO depolaması boş ya da
yeniyken işe yarar: kayıt DO'da yoksa ilk erişimde KV kopyasından alınır; DO'da
kayıt varsa KV hiç okunmaz ve geri yükleme o kaydı değiştirmez.

Dosya adı eşlemesi kayıpsızdır: anahtardaki her `:` çift alt çizgiye (`__`)
çevrilir. Kurtarma yalnızca **ilk** `__` dizisini (önek ayırıcısını) `:`
yapar; `sed 's/__/:/g'` kullanmayın. Kimlikler base64url olduğu için `_`
(hatta `tok__abc` gibi çift alt çizgi) içerebilir; global değiştirme bu
kimlikleri bozar ve token iptal/sıfırlama sırasında bulunamaz. Alt çizgili
kimlikle kurtarma `test/pilot.test.ts` içinde sınanır.

```bash
export KV_ID=<PILOT_ACCESS namespace id>
mkdir -p kv-backup

# token: ve token-id: anahtarlarını tek tek yedekle (değerler JSON/metin)
npx wrangler kv key list --namespace-id "$KV_ID" --remote \
  | jq -r '.[].name | select(startswith("token:") or startswith("token-id:"))' \
  | while IFS= read -r key; do
      file="kv-backup/${key//:/__}.json"
      npx wrangler kv key get "$key" --namespace-id "$KV_ID" --remote --text > "$file"
    done
```

Kurtarma:

```bash
for file in kv-backup/*.json; do
  # Yalnızca ilk `__` önek ayırıcısıdır; kimlikteki `_` korunur.
  key=$(basename "$file" .json | sed 's/__/:/')
  npx wrangler kv key put "$key" --namespace-id "$KV_ID" --remote --path "$file"
done
```

- Yedek ve kurtarma turunu boş bir namespace'te doğrulayın: yedeği alın,
  `kv-backup/` içindeki dosya adlarının `token__<hash>.json` /
  `token-id__<id>.json` olduğunu kontrol edin, kurtarma komutunu çalıştırın ve
  `wrangler kv key list` çıktısında `token:` / `token-id:` anahtarlarının
  birebir geri geldiğini görün.
- Yedeği `token-id:` diziniyle birlikte alın; yalnız `token:` anahtarları
  kurtarılırsa kayıtlar hash ile var olur ama id ile yönetilemez.
- `wrangler kv bulk get` / `bulk put` beta komutları da kullanılabilir; biçim
  sürümden sürüme değişebileceği için yukarıdaki tek tek yöntem önerilir.
- Geri yüklemeden sonra `GET /admin/tokens` ile kayıtları doğrulayın.
- Secret'lar KV'de değildir; `ADMIN_TOKEN` ve `SIGNING_KEY` ayrıca yedeklenmeli.

## Kalan riskler

- **Durable Object tek örnektir.** Tüm pilot güvenlik işlemleri `pilot` adlı
  tek DO örneğinden geçer; bu ölçekte yarışları önlemek için bilinçli bir
  seçimdir, yüksek trafikte darboğaz olur. Ölçek gerekirse token hash'ine göre
  parçalanabilir.
- **KV kopyası gecikebilir.** Güvenlik kararları DO'daki yetkili kayda dayanır,
  bu yüzden KV'nin nihai tutarlılığı erişim kararlarını etkilemez. KV yazması
  yazma sınırı ya da ağ hatasıyla başarısız olursa yedek kopya gecikebilir;
  yönetim listesi DO kayıtlarını KV görünümünün üzerine yazar. KV kopyası
  asıl olarak DO depolaması kaybedildiğinde kurtarma içindir.
- **Cihaz kanıtı yoktur.** Parmak izi yalnızca açık anahtardan türetilir; donanım
  attestation'ı ya da cihaz kimliği doğrulaması yoktur. Token'ı ele geçiren kişi
  cihazı sıfırlatıp yeniden bağlayabilir.
- **Hız sınırı yoktur.** Token'lar 256 bit rastgele olduğu için tahmin pratik
  değildir; yine de dağıtımda Cloudflare Rate Limiting / WAF düşünülmeli.
- **Açık token tek seferliktir.** Kurtarılamaz; kaybı yeni token gerektirir.
- Güncelleme dağıtımı bu dilimin dışındadır; `docs/architecture/pilot-access-and-updates.puml`
  içindeki güncelleme bölümü sonraki dilimde tamamlanacak.
