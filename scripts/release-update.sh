#!/usr/bin/env bash
# Tek komutla güncelleme yayını: sertleştirilmiş pilot build'i alır, Sparkle EdDSA ile imzalar,
# appcast.xml'i günceller ve Worker'ın KV'sine yükler.
#
# Gerekli değişkenler (hepsi zorunlu):
#   GHOSTLENS_BUILD_ID, GHOSTLENS_PILOT_URL, GHOSTLENS_PILOT_SIGNING_KEY   # scripts/build-app.sh ile aynı
#   GHOSTLENS_UPDATE_BASE        # https://<worker>.<hesap>.workers.dev/updates
#   GHOSTLENS_UPDATE_PUBLIC_KEY  # Sparkle EdDSA AÇIK anahtar
#   GHOSTLENS_BUILD_NUMBER       # CFBundleVersion; yayımlanmış en büyükten büyük olmalı
#   GHOSTLENS_SPARKLE_KEY_FILE   # Sparkle EdDSA ÖZEL anahtar dosyası; repo ve KV dışında durur
# İsteğe bağlı:
#   GHOSTLENS_RELEASE_NOTES      # sürüm notları dosyası (Markdown/metin); yoksa kısa varsayılan not
#   GHOSTLENS_SHORT_VERSION      # CFBundleShortVersionString; verilmezse Info.plist'tekiyle gider
#   DRY_RUN=1                    # üretir ve doğrular, KV'ye yüklemez
#
# Reddettikleri: aynı build numarasını ikinci kez yayımlamak, daha küçük numara, imza üretilemeyen paket.
# Not: dosyalar R2 yerine Worker'ın KV'sine yazılır (25 MiB sınırı; kart gerektirmez).
# Anahtar kuralı: özel anahtar yalnız GHOSTLENS_SPARKLE_KEY_FILE ile okunur, çıktıya/depoya/KV'ye girmez.
set -euo pipefail
cd "$(dirname "$0")/.."

need() { [[ -n "${!1:-}" ]] || { echo "Hata: $1 verilmeli." >&2; exit 2; }; }
for v in GHOSTLENS_BUILD_ID GHOSTLENS_PILOT_URL GHOSTLENS_PILOT_SIGNING_KEY GHOSTLENS_UPDATE_BASE \
         GHOSTLENS_UPDATE_PUBLIC_KEY GHOSTLENS_BUILD_NUMBER GHOSTLENS_SPARKLE_KEY_FILE; do need "$v"; done

BUILD_ID="$GHOSTLENS_BUILD_ID"
NUMBER="$GHOSTLENS_BUILD_NUMBER"
BASE="${GHOSTLENS_UPDATE_BASE%/}"
# Worker dosyaları /updates/<build-id>/<dosya> yolundan sunar; taban bu yolla bitmeli.
case "$BASE" in
    https://*/updates) ;;
    *) echo "Hata: GHOSTLENS_UPDATE_BASE https://<worker>/updates biçiminde olmalı." >&2; exit 2 ;;
esac
KEY_FILE="$GHOSTLENS_SPARKLE_KEY_FILE"
[[ -f "$KEY_FILE" ]] || { echo "Hata: Sparkle özel anahtar dosyası yok: $KEY_FILE" >&2; exit 2; }
case "$(cd "$(dirname "$KEY_FILE")" && pwd)/" in
    "$PWD"/*) echo "Hata: özel anahtar depo klasörünün içinde olmamalı." >&2; exit 2 ;;
esac

find_sign_tool() { find .build/artifacts -type f -name sign_update -perm -u+x 2>/dev/null | head -1 || true; }
SIGN_TOOL="$(find_sign_tool)"
if [[ -z "$SIGN_TOOL" ]]; then
    swift package resolve >/dev/null   # temiz checkout'ta .build/artifacts henüz yok
    SIGN_TOOL="$(find_sign_tool)"
fi
[[ -n "$SIGN_TOOL" ]] || { echo "Hata: Sparkle sign_update aracı bulunamadı." >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# 1) Aynı/daha küçük build numarasını yayımlamayı reddet. Kontrol, Worker'ın önbellekli URL'sinden değil,
#    iki bağımsız yerden yapılır: (a) bu makinedeki yayın defteri (güçlü tutarlı), (b) KV API'si (kenar önbelleği yok).
LEDGER_DIR=".signing/release-ledger"
LEDGER="$LEDGER_DIR/$BUILD_ID.txt"
mkdir -p "$LEDGER_DIR"
ZIP_NAME="Ghostlens-$BUILD_ID-$NUMBER.zip"
kv() { (cd Worker && npx --no-install wrangler kv key "$@" --binding PILOT_ACCESS --remote); }
KV_KEYS="$(kv list --prefix "updates:$BUILD_ID:" 2>/dev/null)" \
    || { echo "Hata: KV anahtarları okunamadı (wrangler login açık mı?); yayın durduruldu." >&2; exit 1; }
if grep -qF "\"updates:$BUILD_ID:$ZIP_NAME\"" <<<"$KV_KEYS"; then
    echo "Hata: build $NUMBER zaten KV'de var ($ZIP_NAME); aynı numara ikinci kez yayımlanamaz." >&2; exit 1
fi
if grep -qF "\"updates:$BUILD_ID:appcast.xml\"" <<<"$KV_KEYS"; then
    kv get "updates:$BUILD_ID:appcast.xml" > "$WORK/appcast.xml" 2>/dev/null \
        || { echo "Hata: mevcut appcast okunamadı; yayın durduruldu." >&2; exit 1; }
fi
FEED="$BASE/$BUILD_ID/appcast.xml"
python3 -I - "$WORK/appcast.xml" "$NUMBER" "$LEDGER" <<'PY'
import os, re, sys
path, number, ledger = sys.argv[1], int(sys.argv[2]), sys.argv[3]
versions = []
if os.path.exists(path):
    versions += [int(v) for v in re.findall(r"<sparkle:version>(\d+)</sparkle:version>", open(path).read())]
if os.path.exists(ledger):
    versions += [int(l) for l in open(ledger).read().split() if l.isdigit()]
if number in versions:
    sys.exit(f"Hata: build {number} zaten yayımlanmış; aynı numara ikinci kez yayımlanamaz.")
if versions and number < max(versions):
    sys.exit(f"Hata: build {number}, yayımlanmış en büyük {max(versions)} değerinden küçük.")
PY

SHORT="${GHOSTLENS_SHORT_VERSION:-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)}"
export GHOSTLENS_SHORT_VERSION="$SHORT"   # paketin Hakkında sürümü appcast'tekiyle aynı olsun

# 2) Sertleştirilmiş build'i al (build-app.sh kendi doğrulamalarını çalıştırır).
scripts/build-app.sh
ZIP_SRC="build/Ghostlens-$BUILD_ID.zip"
cp "$ZIP_SRC" "$WORK/$ZIP_NAME"

# 3) EdDSA imzası. İmza üretilemezse ya da çıktıda yoksa durur.
SIG_OUT="$("$SIGN_TOOL" --ed-key-file "$KEY_FILE" "$WORK/$ZIP_NAME")"
ED_SIG="$(printf '%s' "$SIG_OUT" | sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p')"
LENGTH="$(stat -f%z "$WORK/$ZIP_NAME")"
[[ -n "$ED_SIG" && -n "$LENGTH" ]] || { echo "Hata: paket imzalanamadı; yayımlanmıyor." >&2; exit 1; }

NOTES_FILE="${GHOSTLENS_RELEASE_NOTES:-}"
NOTES_NAME="notes-$NUMBER.html"

# 4) Sürüm notları HTML'i ve appcast.
python3 -I - "$WORK" "$NOTES_FILE" "$NOTES_NAME" "$SHORT" "$NUMBER" <<'PY'
import html, os, sys
work, notes_file, name, short, number = sys.argv[1:6]
text = open(notes_file, encoding="utf-8").read() if notes_file else f"Ghostlens {short} (build {number}) sürümü."
body = "".join(f"<p>{html.escape(p)}</p>" for p in text.strip().split("\n\n"))
open(os.path.join(work, name), "w", encoding="utf-8").write(
    f'<!doctype html><meta charset="utf-8"><title>Ghostlens {html.escape(short)}</title>{body}')
PY

python3 -I - "$WORK/appcast.xml" "$BASE/$BUILD_ID" "$BUILD_ID" "$NUMBER" "$SHORT" "$ZIP_NAME" "$NOTES_NAME" "$ED_SIG" "$LENGTH" <<'PY'
import email.utils, os, sys
path, root, channel, number, short, zip_name, notes, sig, length = sys.argv[1:10]
item = f"""    <item>
      <title>Ghostlens {short}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{number}</sparkle:version>
      <sparkle:shortVersionString>{short}</sparkle:shortVersionString>
      <sparkle:channel>{channel}</sparkle:channel>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>{root}/{notes}</sparkle:releaseNotesLink>
      <enclosure url="{root}/{zip_name}" length="{length}" type="application/octet-stream" sparkle:edSignature="{sig}"/>
    </item>
"""
if os.path.exists(path):
    xml = open(path, encoding="utf-8").read()
    marker = "<language>tr</language>\n"
    xml = xml.replace(marker, marker + item, 1) if marker in xml else xml.replace("</channel>", item + "  </channel>", 1)
else:
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Ghostlens {channel}</title>
    <language>tr</language>
{item}  </channel>
</rss>
"""
open(path, "w", encoding="utf-8").write(xml)
PY
python3 -I -c 'import sys, xml.dom.minidom as m; m.parse(sys.argv[1])' "$WORK/appcast.xml"

if [[ "${DRY_RUN:-0}" == "1" ]]; then
    cp "$WORK/appcast.xml" build/appcast-dry-run.xml
    echo "DRY_RUN: KV anahtarları: updates:$BUILD_ID:appcast.xml, updates:$BUILD_ID:$ZIP_NAME, updates:$BUILD_ID:$NOTES_NAME"
    echo "DRY_RUN: yüklenmedi. Üretilen appcast: build/appcast-dry-run.xml (paket $ZIP_NAME, $LENGTH bayt)"
    exit 0
fi

# 5) KV'ye yükle: önce paket ve notlar, appcast en son (kullanıcı yarım yayın görmesin).
# Worker/wrangler.jsonc'deki PILOT_ACCESS KV'sine yazar (kart gerektirmez); anahtar: updates:<build-id>:<dosya>.
put() { (cd Worker && npx --no-install wrangler kv key put "updates:$BUILD_ID:$1" --path "$WORK/$1" --binding PILOT_ACCESS --remote); }
put "$ZIP_NAME"
put "$NOTES_NAME"
put appcast.xml
echo "$NUMBER" >> "$LEDGER"   # yayın defteri: numara ancak yükleme başarılıysa yazılır
echo "Yayımlandı: $FEED (build $NUMBER)"
