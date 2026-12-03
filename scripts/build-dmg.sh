#!/usr/bin/env bash
# Ghostlens.app paketinden sürükle-bırak kurulumlu macOS disk görüntüsü (build/Ghostlens.dmg) üretir.
# Kullanım:
#   ./scripts/build-dmg.sh                   # önce build-app.sh çalıştırır ve build/Ghostlens.dmg üretir
#   ./scripts/build-dmg.sh --skip-build      # mevcut build/Ghostlens.app paketini yeniden paketler
#   ./scripts/build-dmg.sh --keep-signature  # uygulamanın mevcut imzasını korur
set -euo pipefail
cd "$(dirname "$0")/.."

SKIP_BUILD=0
KEEP_SIGNATURE=0
for arg in "$@"; do
    case "$arg" in
        --skip-build) SKIP_BUILD=1 ;;
        --keep-signature) KEEP_SIGNATURE=1 ;;
        *) echo "Bilinmeyen seçenek: $arg" >&2; exit 2 ;;
    esac
done

if [[ "$SKIP_BUILD" == "0" ]]; then
    ./scripts/build-app.sh
fi

APP="build/Ghostlens.app"
DMG="build/Ghostlens.dmg"

[[ -d "$APP" ]] || { echo "Hata: $APP bulunamadı. Önce ./scripts/build-app.sh çalıştırın." >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto "$APP" "$STAGE/Ghostlens.app"

# Dağıtım DMG'sinde Apple Developer ID yoksa yerel (.signing) sertifika yerine standart ad-hoc imza kullan.
# Yerel sertifika başka Mac'lerde (ve login keychain'de) bulunmadığı için Gatekeeper/Gizlilik ekranında
# "Yine de Aç" akışını bozabiliyor; ad-hoc imza (CI'daki gibi) açık kaynak macOS dağıtımının standardıdır.
if [[ "$KEEP_SIGNATURE" == "0" && -z "${GHOSTLENS_SIGN_IDENTITY:-}" ]]; then
    codesign --force --deep --sign - --identifier com.arifferarslan.ekranasistani "$STAGE/Ghostlens.app"
    codesign --verify --strict --deep "$STAGE/Ghostlens.app"
fi

ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/KURULUM.txt" <<'EOF'
Ghostlens Kurulumu (macOS Apple Silicon)
========================================

1) Ghostlens.app dosyasını Applications (Uygulamalar) klasörüne sürükleyin.

2) Tarayıcıdan indirdiğiniz için macOS "geliştirici doğrulanamadı" veya
   "Çöp Sepetine Taşı" uyarısı gösterirse:
   - "Çöp Sepetine Taşı" yerine "Bitti" (Done) düğmesine basın.
   - Sistem Ayarları > Gizlilik ve Güvenlik ekranında en alttan
     "Yine de Aç" (Open Anyway) düğmesine tıklayın.
   - Alternatif (Terminal):
     xattr -cr /Applications/Ghostlens.app

3) macOS uyarısı olmadan tek satırda kurmak için (Terminal):
   curl -fsSL https://ghostlens.fulcrax.com/install.sh | bash
EOF

rm -f "$DMG"
hdiutil create \
    -volname "Ghostlens" \
    -srcfolder "$STAGE" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG" >/dev/null

# Üretilen DMG'nin bütünlüğünü doğrula.
hdiutil verify "$DMG" >/dev/null

SIZE_HR="$(ls -lh "$DMG" | awk '{print $5}')"
SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"
echo "DMG hazır: $DMG ($SIZE_HR, sha256: $SHA256)"
