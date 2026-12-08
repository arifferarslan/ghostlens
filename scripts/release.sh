#!/usr/bin/env bash
# Ghostlens'in herkese açık sürümünü yayına hazırlar: uygulamayı derler, Sparkle güncelleme paketini
# EdDSA ile imzalar, appcast.xml'i ve kurulum DMG'sini site/public altına yazar.
# PR ile main'e birleşince GitHub Actions (.github/workflows/deploy.yml) siteyle birlikte Cloudflare'e yayınlar;
# kurulu uygulamalar denetimde yeni sürümü görür, kurulum komutu (install.sh) da aynı sürümün DMG'sini verir.
# Prosedür: docs/yayin.md
#
# Kullanım:
#   GHOSTLENS_SHORT_VERSION=0.2.0 scripts/release.sh
#   GHOSTLENS_SHORT_VERSION=0.2.1 GHOSTLENS_RELEASE_NOTES=notlar.md scripts/release.sh
#
# İsteğe bağlı değişkenler:
#   GHOSTLENS_BUILD_NUMBER       CFBundleVersion; verilmezse yayımlanmış en büyük numara + 1
#   GHOSTLENS_RELEASE_NOTES      sürüm notları (düz metin/Markdown; boş satırlar paragraf ayırır)
#   GHOSTLENS_SPARKLE_KEY_FILE   Sparkle EdDSA ÖZEL anahtar (varsayılan ~/.config/ghostlens/sparkle-ed25519.key)
#   GHOSTLENS_UPDATE_PUBLIC_KEY  Sparkle EdDSA AÇIK anahtar (varsayılan ~/.config/ghostlens/sparkle-public-key.txt)
#   GHOSTLENS_FEED_URL           uygulamaya gömülen besleme adresi (varsayılan https://ghostlens.fulcrax.com/updates/appcast.xml)
#   GHOSTLENS_UPDATES_DIR        appcast ve paketin yazılacağı klasör (varsayılan site/public/updates)
#   GHOSTLENS_SKIP_DMG=1         kurulum DMG'sini üretme (yalnız test yayınları için)
#
# İmza: Apple Developer ID (GHOSTLENS_SIGN_IDENTITY) yoksa standart ad-hoc imza kullanılır.
# Yerel kendinden imzalı sertifika başka Mac'lerde güvenilir olmadığından macOS Erişilebilirlik
# (TCC) iznini CSSMERR_TP_NOT_TRUSTED ile reddeder. Güncelleme bütünlüğü Sparkle EdDSA ile korunur.
# Özel anahtar yalnız okunur; depoya, çıktıya veya siteye girmez.
set -euo pipefail
cd "$(dirname "$0")/.."

SHORT="${GHOSTLENS_SHORT_VERSION:-}"
[[ "$SHORT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Hata: GHOSTLENS_SHORT_VERSION=1.2.3 biçiminde verilmeli." >&2; exit 2; }

CONFIG="$HOME/.config/ghostlens"
KEY_FILE="${GHOSTLENS_SPARKLE_KEY_FILE:-$CONFIG/sparkle-ed25519.key}"
PUB_KEY="${GHOSTLENS_UPDATE_PUBLIC_KEY:-$(cat "$CONFIG/sparkle-public-key.txt" 2>/dev/null || true)}"
FEED_URL="${GHOSTLENS_FEED_URL:-https://ghostlens.fulcrax.com/updates/appcast.xml}"
UPDATES_DIR="${GHOSTLENS_UPDATES_DIR:-site/public/updates}"
NOTES_FILE="${GHOSTLENS_RELEASE_NOTES:-}"

[[ -f "$KEY_FILE" ]] || { echo "Hata: Sparkle özel anahtar dosyası yok: $KEY_FILE" >&2; exit 2; }
case "$(cd "$(dirname "$KEY_FILE")" && pwd)/" in
    "$PWD"/*) echo "Hata: özel anahtar depo klasörünün içinde olmamalı." >&2; exit 2 ;;
esac
[[ -n "$PUB_KEY" ]] || { echo "Hata: Sparkle açık anahtarı bulunamadı (GHOSTLENS_UPDATE_PUBLIC_KEY)." >&2; exit 2; }
[[ "$FEED_URL" == https://*/appcast.xml ]] || { echo "Hata: GHOSTLENS_FEED_URL https://.../appcast.xml olmalı." >&2; exit 2; }
[[ -z "$NOTES_FILE" || -f "$NOTES_FILE" ]] || { echo "Hata: sürüm notları dosyası yok: $NOTES_FILE" >&2; exit 2; }
BASE_URL="${FEED_URL%/appcast.xml}"

find_tool() { find .build/artifacts -type f -name "$1" -perm -u+x 2>/dev/null | head -1 || true; }
SIGN_TOOL="$(find_tool sign_update)"
if [[ -z "$SIGN_TOOL" ]]; then
    swift package resolve >/dev/null
    SIGN_TOOL="$(find_tool sign_update)"
fi
[[ -n "$SIGN_TOOL" ]] || { echo "Hata: Sparkle sign_update aracı bulunamadı." >&2; exit 1; }

# 1) Build numarası: yayımlanmış en büyükten büyük olmalı (aynı numara iki kez yayımlanmaz).
mkdir -p "$UPDATES_DIR"
APPCAST="$UPDATES_DIR/appcast.xml"
PUBLISHED_MAX="$(python3 -I - "$APPCAST" <<'PY'
import os, re, sys
p = sys.argv[1]
vs = [int(v) for v in re.findall(r"<sparkle:version>(\d+)</sparkle:version>", open(p).read())] if os.path.exists(p) else []
print(max(vs) if vs else 1)
PY
)"
NUMBER="${GHOSTLENS_BUILD_NUMBER:-$((PUBLISHED_MAX + 1))}"
[[ "$NUMBER" =~ ^[0-9]+$ ]] || { echo "Hata: GHOSTLENS_BUILD_NUMBER bir tam sayı olmalı." >&2; exit 2; }
(( NUMBER > PUBLISHED_MAX )) || { echo "Hata: build $NUMBER, yayımlanmış en büyük ($PUBLISHED_MAX) değerinden büyük olmalı." >&2; exit 2; }
echo "Sürüm: $SHORT (build $NUMBER) · besleme: $FEED_URL"

# 2) Derle (Developer ID yoksa standart ad-hoc imzalı, besleme adresi ve açık anahtar gömülü).
ADHOC_FLAG=0
[[ -z "${GHOSTLENS_SIGN_IDENTITY:-}" ]] && ADHOC_FLAG=1
GHOSTLENS_ADHOC_SIGN="$ADHOC_FLAG" \
GHOSTLENS_FEED_URL="$FEED_URL" GHOSTLENS_UPDATE_PUBLIC_KEY="$PUB_KEY" \
GHOSTLENS_BUILD_NUMBER="$NUMBER" GHOSTLENS_SHORT_VERSION="$SHORT" \
    scripts/build-app.sh
APP="build/Ghostlens.app"
codesign --verify --strict --deep --verbose=2 "$APP"

# 3) Güncelleme paketi (zip) ve EdDSA imzası.
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ZIP_NAME="Ghostlens-$NUMBER.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/$ZIP_NAME"
ED_SIG="$("$SIGN_TOOL" --ed-key-file "$KEY_FILE" -p "$WORK/$ZIP_NAME")"
LENGTH="$(stat -f%z "$WORK/$ZIP_NAME")"
[[ -n "$ED_SIG" && "$LENGTH" -gt 0 ]] || { echo "Hata: paket imzalanamadı; yayımlanmıyor." >&2; exit 1; }

# 4) Sürüm notları ve appcast (yalnız en son sürüm listelenir; eski paketler silinir).
NOTES_NAME="notes-$NUMBER.html"
python3 -I - "$WORK/$NOTES_NAME" "$NOTES_FILE" "$SHORT" <<'PY'
import html, sys
out, notes_file, short = sys.argv[1:4]
text = open(notes_file, encoding="utf-8").read() if notes_file else f"Ghostlens {short} yayında."
body = "".join(f"<p>{html.escape(p).replace(chr(10), '<br>')}</p>" for p in text.strip().split("\n\n"))
style = "body{font:13px -apple-system,BlinkMacSystemFont,sans-serif;margin:12px;color:#222}" \
        "@media(prefers-color-scheme:dark){body{color:#eee;background:transparent}}"
open(out, "w", encoding="utf-8").write(
    f'<!doctype html><meta charset="utf-8"><title>Ghostlens {html.escape(short)}</title><style>{style}</style>{body}')
PY
python3 -I - "$WORK/appcast.xml" "$BASE_URL" "$NUMBER" "$SHORT" "$ZIP_NAME" "$NOTES_NAME" "$ED_SIG" "$LENGTH" <<'PY'
import email.utils, sys
out, base, number, short, zip_name, notes, sig, length = sys.argv[1:9]
open(out, "w", encoding="utf-8").write(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Ghostlens</title>
    <language>tr</language>
    <item>
      <title>Ghostlens {short}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{number}</sparkle:version>
      <sparkle:shortVersionString>{short}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>{base}/{notes}</sparkle:releaseNotesLink>
      <enclosure url="{base}/{zip_name}" length="{length}" type="application/octet-stream" sparkle:edSignature="{sig}"/>
    </item>
  </channel>
</rss>
""")
PY
python3 -I -c 'import sys, xml.dom.minidom as m; m.parse(sys.argv[1])' "$WORK/appcast.xml"

find "$UPDATES_DIR" -maxdepth 1 \( -name 'Ghostlens-*.zip' -o -name 'notes-*.html' \) -delete
cp "$WORK/$ZIP_NAME" "$WORK/$NOTES_NAME" "$UPDATES_DIR/"
cp "$WORK/appcast.xml" "$APPCAST"   # appcast en son yazılır

# 5) Kurulum DMG'si (install.sh bunu indirir); aynı imzalı uygulama.
if [[ "${GHOSTLENS_SKIP_DMG:-0}" != "1" ]]; then
    scripts/build-dmg.sh --skip-build --keep-signature
    mkdir -p site/public/downloads
    cp build/Ghostlens.dmg site/public/downloads/Ghostlens.dmg
fi

# 6) appcast, güncelleme paketi ve DMG aynı sürümü göstermeli (CI de aynı denetimi yapar).
if [[ "${GHOSTLENS_SKIP_DMG:-0}" != "1" && "$UPDATES_DIR" == "site/public/updates" ]]; then
    scripts/check-release-consistency.sh --expect "$SHORT"
fi

echo ""
echo "Hazır: Ghostlens $SHORT (build $NUMBER)"
echo "  $APPCAST"
echo "  $UPDATES_DIR/$ZIP_NAME ($LENGTH bayt)"
echo "Sonraki adım: docs/yayin.md › 5. adım (commit, PR, main'e birleştir; Actions yayınlar)."
