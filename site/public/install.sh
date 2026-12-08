#!/usr/bin/env bash
# Ghostlens — macOS tek satır kurulum betiği (tarayıcı karantinası olmadan kurar)
# Kullanım:
#   curl -fsSL https://ghostlens.fulcrax.com/install.sh | bash
set -euo pipefail

APP_NAME="Ghostlens.app"
DEST_DIR="/Applications"
DEST_APP="$DEST_DIR/$APP_NAME"
# Asıl adres; DNS değişikliği yayılırken veya alan adına ulaşılamazsa Cloudflare'in sabit adresine düşülür.
DMG_URLS=(
  "https://ghostlens.fulcrax.com/download?src=install-sh"
  "https://ghostlens-site.ghostlens-pilot-worker.workers.dev/download?src=install-sh-yedek"
)

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Hata: Ghostlens yalnızca macOS için geliştirilmiştir." >&2
  exit 1
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Hata: Ghostlens şu an Apple Silicon (M serisi) Mac'leri destekler." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
MOUNT_DIR="$TMP_DIR/mount"
DMG_FILE="$TMP_DIR/Ghostlens.dmg"
mkdir -p "$MOUNT_DIR"

cleanup() {
  if mount | grep -qF "$MOUNT_DIR"; then
    hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "Ghostlens indiriliyor..."
downloaded=0
for url in "${DMG_URLS[@]}"; do
  if curl -fSL --progress-bar "$url" -o "$DMG_FILE" && hdiutil imageinfo "$DMG_FILE" >/dev/null 2>&1; then
    downloaded=1
    break
  fi
  echo "Bu adresten indirilemedi, yedek adres deneniyor..." >&2
done
if [[ "$downloaded" != "1" ]]; then
  echo "Hata: Ghostlens indirilemedi. İnternet bağlantını kontrol edip tekrar dene." >&2
  exit 1
fi

echo "Paket açılıyor..."
hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT_DIR" "$DMG_FILE" -quiet

if [[ ! -d "$MOUNT_DIR/$APP_NAME" ]]; then
  echo "Hata: İndirilen pakette $APP_NAME bulunamadı." >&2
  exit 1
fi

# Açık bir Ghostlens örneği varsa güncelleme öncesi kapat.
pkill -x EkranAsistani 2>/dev/null || true

echo "Uygulamalar klasörüne kuruluyor..."
if [[ -w "$DEST_DIR" ]]; then
  rm -rf "$DEST_APP"
  ditto "$MOUNT_DIR/$APP_NAME" "$DEST_APP"
  /usr/bin/xattr -dr com.apple.quarantine "$DEST_APP" >/dev/null 2>&1 || true
else
  sudo rm -rf "$DEST_APP"
  sudo ditto "$MOUNT_DIR/$APP_NAME" "$DEST_APP"
  sudo /usr/bin/xattr -dr com.apple.quarantine "$DEST_APP" >/dev/null 2>&1 || true
fi

# Önceki sürümden kalan eski imza kaydı Erişilebilirlik iznini kilitlemesin.
/usr/bin/tccutil reset Accessibility com.arifferarslan.ekranasistani >/dev/null 2>&1 || true

echo ""
echo "Ghostlens kuruldu: $DEST_APP"

if [[ "${GHOSTLENS_NO_OPEN:-0}" != "1" ]]; then
  echo "Ghostlens başlatılıyor..."
  open "$DEST_APP"
fi
