# Yayın prosedürü

**Tek kaynak: `github.com/arifferarslan/ghostlens` (public), dal `main`.** Uygulama, site ve öneri Worker'ı
buradan yayınlanır. `ghostlens-private` devre dışıdır (bkz. [Private repo nasıl devreden çıktı](#private-repo-nasıl-devreden-çıktı)).

| Parça | Klasör | Cloudflare Worker | Adres | Yayınlayan |
|---|---|---|---|---|
| Uygulama | `Sources/`, `Resources/` | — | GitHub Release + site | Yerel `scripts/release.sh` (imza) → PR |
| Tanıtım sitesi, kurulum, appcast | `site/` | `ghostlens-site` | https://ghostlens.fulcrax.com | `deploy-site.yml` |
| Öneri / pilot API'si | `Worker/` | `ghostlens-pilot` | https://ghostlens-pilot.ghostlens-pilot-worker.workers.dev | `deploy-worker.yml` |

Uygulama güncellemeyi `https://ghostlens.fulcrax.com/updates/appcast.xml` adresinden denetler; yeni kurulum
`/install.sh` → `/download` → `site/public/downloads/Ghostlens.dmg` yolunu izler. **Üçü (appcast, güncelleme zip'i, DMG)
her zaman aynı sürümü gösterir**; `scripts/check-release-consistency.sh` bunu her PR'da ve her yayında denetler.

## Repoda ne var, ne yok

Public repo **yalnız kod ve sitenin kaynağı**dır. Video, reklam/tanıtım videoları, pazarlama taslakları (`brag-output/`)
repoya girmez (`.gitignore`: `*.mp4`, `*.mov`, `*.webm`, `site/public/video/`).

Sitenin kullandığı video (`/video/gercek-kayit.mp4`) **`site-medya` adlı GitHub Release'inde** durur.
`site/medya.lock` hangi dosyanın nereden geleceğini ve sha256'sını yazar; CI ve yayın öncesinde
`scripts/fetch-site-media.sh` dosyayı indirip doğrular. Videoyu değiştirmek için:

```bash
gh release upload site-medya yeni-video.mp4 --clobber -R arifferarslan/ghostlens
shasum -a 256 yeni-video.mp4   # site/medya.lock satırını güncelle, PR aç
```

## Otomasyon

| Workflow | Ne zaman | Ne yapar |
|---|---|---|
| `ci.yml` | Her PR, `main`'e her birleşme | Swift derleme + test; Worker `tsc --noEmit` + `npm test` + dry-run; site statik denetimi + dry-run; appcast ↔ zip ↔ DMG tutarlılığı (macOS'ta DMG içi dahil) |
| `deploy-site.yml` | `main`'de `site/**` değişince (veya elle) | Denetim → `wrangler deploy` → canlı doğrulama (appcast, zip, `/download` DMG'si, `/install.sh`, video) |
| `deploy-worker.yml` | `main`'de `Worker/**` değişince (veya elle) | Test → `wrangler deploy` → `POST /v1/feedback {}` → `invalid_category` |
| `release.yml` | `v*.*.*` etiketi push edilince | Etiket `main`'de mi + dosyalar etiket sürümünde mi + canlı site bu sürümde mi → GitHub Release (DMG, zip, appcast) |

**Yerelde kalan tek adım imzalamadır:** Sparkle EdDSA özel anahtarı (`~/.config/ghostlens/sparkle-ed25519.key`)
yalnız bu Mac'te durur; CI ona erişmez. `scripts/release.sh` derler, imzalar ve dosyaları `site/public/` altına yazar.

## Yeni sürüm yayınlamak

Örnek: 0.2.6. Her adım bir öncekinin yeşil olmasını bekler.

1. **Dal aç:** `git switch main && git pull && git switch -c release/0.2.6`
2. **Sürüm notu:** `docs/surum-notlari/0.2.6.md` (GitHub Release metni olur) ve `site/public/surum-notlari.html`'e yeni madde.
3. **Sürüm numarası:** `Resources/Info.plist` → `CFBundleShortVersionString` = `0.2.6`, `CFBundleVersion` = önceki build + 1.
4. **Derle ve imzala (yerel):**
   ```bash
   GHOSTLENS_SHORT_VERSION=0.2.6 GHOSTLENS_RELEASE_NOTES=docs/surum-notlari/0.2.6.md scripts/release.sh
   ```
   Sonda `Tutarlı: appcast 0.2.6 (build N)` görmelisin. Görmezsen durma noktasıdır.
5. **Commit + PR:**
   ```bash
   git add -A Resources/Info.plist docs/surum-notlari site/public
   git commit   # "Ghostlens 0.2.6 sürümünü yayınla" + Ajan satırı
   git push -u origin release/0.2.6
   gh pr create --fill
   ```
6. **CI yeşil olunca birleştir** (GitHub'da "Squash and merge"). `deploy-site.yml` siteyi yayınlar ve canlıyı doğrular.
7. **Etiket:** Site yayını yeşil olduktan sonra:
   ```bash
   git switch main && git pull
   git tag v0.2.6 && git push origin v0.2.6
   ```
   `release.yml` GitHub Release'i oluşturur. Site henüz 0.2.6'yı sunmuyorsa bilerek düşer.
8. **Canlı doğrulama (elle, 1 dk):** `scripts/verify-live.sh` → `Canlı doğrulama: TAMAM`.

Yalnız site metni veya yalnız Worker değişikliği: 1, 5, 6. adımlar yeter (sürüm yok, etiket yok).

## Canlı doğrulama

`scripts/verify-live.sh` şunları denetler; elle de bakılabilir:

```bash
curl -s https://ghostlens.fulcrax.com/updates/appcast.xml | grep shortVersionString   # beklenen sürüm
curl -sI https://ghostlens.fulcrax.com/install.sh | head -1                            # 200
curl -sI https://ghostlens.fulcrax.com/video/gercek-kayit.mp4 | head -1                # 200
curl -s -X POST -H 'content-type: application/json' -d '{}' \
  https://ghostlens-pilot.ghostlens-pilot-worker.workers.dev/v1/feedback              # invalid_category
```

Betik ayrıca canlı `/download` DMG'sinin ve güncelleme zip'inin repodakiyle bayt bayt aynı olduğunu doğrular.

## Geri alma

- **Site veya Worker bozuldu:** Cloudflare panel › Workers & Pages › Worker › Deployments › önceki sürüm › *Rollback*
  (ya da `cd site && npx wrangler rollback`). Ardından **aynı anda** `main`'de hatalı PR'ı GitHub'ın *Revert* düğmesiyle
  geri al; yoksa sonraki birleşme hatalı hâli yeniden yayınlar.
- **Uygulama sürümü kötü:** Sparkle eski sürüme indirmez (build numarası hep artar). Yayılmayı durdurmak için sürüm PR'ını
  revert et (site eski appcast + DMG'ye döner, yeni kullanıcılar eski sürümü alır). Zaten güncelleyenler için düzeltmeyi
  **daha büyük build numarasıyla** yeni sürüm olarak çıkar. Gerekirse GitHub Release'i "pre-release"e çek, silme.

## Secret'lar (değerler burada yazmaz)

| Nerede | Ad | Ne için |
|---|---|---|
| GitHub › Settings › Environments › `production` | `CLOUDFLARE_API_TOKEN` | `wrangler deploy` (site + Worker) |
| GitHub › Settings › Environments › `production` | `CLOUDFLARE_ACCOUNT_ID` | Cloudflare hesap kimliği |
| Cloudflare › `ghostlens-pilot` | `GITHUB_TOKEN` | Öneriyi issue olarak açar (yalnız `Issues: write`) |
| Cloudflare › `ghostlens-pilot` | `SIGNING_KEY`, `ADMIN_TOKEN` | Pilot erişim belgesi imzası, yönetim uçları |
| Cloudflare › `ghostlens-pilot` | `SLACK_WEBHOOK_URL` (isteğe bağlı) | Yeni öneri bildirimi |
| Cloudflare › `ghostlens-site` | `STATS_TOKEN` | `/stats` sayfası |
| Yerel Mac `~/.config/ghostlens/` | `sparkle-ed25519.key` | Güncelleme imzası — **kaybolursa kurulu uygulamalar güncelleme alamaz; şifreli yedekle** |

Cloudflare secret'ları `wrangler secret put <AD>` ile girilir; `wrangler deploy` onlara dokunmaz.

## Bir kerelik kurulum (kullanıcı yapar)

1. **Cloudflare API token'ı:** Cloudflare › My Profile › API Tokens › *Create Token* › şablon **Edit Cloudflare Workers**.
   Account Resources: yalnız Ghostlens hesabı; Zone Resources: yalnız `fulcrax.com`. Token'ı kopyala.
   Hesap kimliği: Workers & Pages sayfasının sağındaki *Account ID*.
2. **GitHub ortamı ve secret'lar:** `ghostlens` › Settings › Environments › *New environment* › `production`.
   *Deployment branches and tags*: **Selected branches** → `main`. İçine `CLOUDFLARE_API_TOKEN` ve
   `CLOUDFLARE_ACCOUNT_ID` secret'larını ekle. (Fork'tan gelen PR'lar bu secret'ları göremez.)
3. **Cloudflare Git bağlantısını kapat** (private repoya bağlıysa iki Worker için de):
   Workers & Pages › `ghostlens-site` › Settings › *Build* › Git repository › **Disconnect**. Aynısını `ghostlens-pilot`
   için yap. Public repoyu Cloudflare'e bağlama: yayın Actions'tan yapılır; iki yol birden açık kalırsa biri diğerini ezer.
   Kontrol: Deployments listesinde yeni kayıtların kaynağı "wrangler" (Actions) olmalı, "Git" değil.
4. **Dal koruması** (`main`): doğrudan push, force push ve silme yasak; PR + üç CI denetimi şart, yöneticiler dahil:
   ```bash
   gh api -X PUT repos/arifferarslan/ghostlens/branches/main/protection --input - <<'JSON'
   {
     "required_status_checks": { "strict": true, "contexts": ["Uygulama (Swift)", "Öneri Worker'ı", "Site"] },
     "enforce_admins": true,
     "required_pull_request_reviews": { "required_approving_review_count": 0 },
     "restrictions": null,
     "allow_force_pushes": false,
     "allow_deletions": false,
     "required_linear_history": true
   }
   JSON
   ```
5. **Site medyası Release'i** (bir kez; video olmadan CI'daki Site denetimi düşer):
   ```bash
   gh release create site-medya --title "Site medyası" --notes "Sitenin kullandığı video; uygulama sürümü değildir." \
     --latest=false -R arifferarslan/ghostlens site/public/video/gercek-kayit.mp4
   ```
6. **İlk deneme:** Actions › *Site yayını* › *Run workflow* (main) → yeşil ve "Canlı doğrulama: TAMAM".

## Private repo nasıl devreden çıktı

`ghostlens-private` silinmez, değiştirilmez; yalnız yayın yolundan çıkarılır:

1. Cloudflare Git bağlantıları kesildi (yukarıda 3. adım) — private'a push artık hiçbir şeyi yayınlamaz.
2. Repo **Archive** edilir (GitHub › Settings › Danger Zone › *Archive this repository*): salt okunur kalır, geçmiş korunur.
3. Yerel klasörde `origin` public repoya çevrilir, private ikinci ad olarak kalır:
   ```bash
   git remote rename origin private
   git remote add origin https://github.com/arifferarslan/ghostlens.git
   git fetch origin && git branch -u origin/main main
   ```
4. Private geçmiş public'e **taşınmadı**: 0.2.5 hâlinin dosyaları tek commit'te kopyalandı. Taşınmayanlar:
   `brag-output/` (pazarlama taslakları ve videolar), site videosu (git yerine `site-medya` Release'inde), `docs/pilot-token-akisi.md` ve `docs/cloudflare-pilot-runbook.md` (kişisel
   e-posta, yerel yollar, pilot kullanıcı işletimi), eski `docs/yayin.md` (sunucu IP'si, DNS ayrıntısı), `.signing/`,
   `build/`, `Worker/node_modules`, `.dev.vars`/`.env`. Bunlar private arşivde ve yerel diskte kalır.

## Asla yapma

- `ghostlens-private`'a push etme; oradan deploy etme.
- `main`'e doğrudan push etme (dal koruması da engeller). Her şey dal + PR + yeşil CI.
- Worktree'den veya bir daldan elle `wrangler deploy` etme (acil geri alma hariç; sonra `main`'i aynı hâle getir).
- appcast ile DMG'yi ayrı ayrı güncelleme: ikisi de yalnız `scripts/release.sh` ile, aynı commit'te değişir.
- `site/public/updates/` veya `downloads/` dosyalarını elle düzenleme.
- Repoya video ya da reklam/tanıtım malzemesi koyma; site medyası `site-medya` Release'ine gider.
- Sparkle özel anahtarını, `.signing/`, `.dev.vars`, `.env`, pilot token'larını repoya koyma; CI secret'ı yapma.
- Aynı build numarasını iki kez yayımlama; etiketi `main`'de olmayan bir commit'e koyma; etiketi taşıma.
