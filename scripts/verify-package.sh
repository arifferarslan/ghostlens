#!/usr/bin/env bash
# Dağıtım ZIP'ini denetler: debug sembolü, açık sır ve imza. Kullanım: scripts/verify-package.sh build/Ghostlens-pilot-1.zip
set -euo pipefail
ZIP="${1:?Kullanım: verify-package.sh <Ghostlens-*.zip>}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ditto -x -k "$ZIP" "$WORK"
APP="$WORK/Ghostlens.app"
BIN="$APP/Contents/MacOS/EkranAsistani"
fail=0
bad() { echo "BAŞARISIZ: $1" >&2; fail=1; }

codesign --verify --strict --deep "$APP" 2>/dev/null || bad "kod imzası geçersiz"

# 1) Debug sembolü yok: DWARF bölümü boş, nm'de stab (hata ayıklama) girdisi yok.
if dwarfdump --debug-info "$BIN" 2>/dev/null | grep -q "DW_TAG"; then bad "DWARF debug bilgisi var"; fi
if nm -a "$BIN" 2>/dev/null | grep -qE ' - [0-9]+ 0000 (SO|OSO|SOL|BNSYM|ENSYM|FUN|GSYM)'; then bad "nm stab girdisi var"; fi

# 2) Açık sır yok: token, özel anahtar ve Worker/yönetim sırları pakette geçmez.
STRINGS="$WORK/strings.txt"
{ strings -a "$BIN"; cat "$APP/Contents/Info.plist"; } > "$STRINGS"
for pattern in 'glp_[A-Za-z0-9_-]{20,}' 'BEGIN [A-Z ]*PRIVATE KEY' 'ADMIN_TOKEN' 'SIGNING_KEY' 'LICENSE_SIGNING_PRIVATE_KEY'; do
    if grep -Eq "$pattern" "$STRINGS"; then bad "pakette sır deseni bulundu: $pattern"; fi
done
# Mühürlenen değerler okunur biçimde durmaz.
PILOT_HOST="$(printf '%s' "${GHOSTLENS_PILOT_URL:-}" | sed -E 's#^https?://([^/:]+).*#\1#')"
if grep -q 'workers\.dev' "$STRINGS"; then bad "Worker adresi düz metin"; fi
if [[ -n "$PILOT_HOST" ]] && grep -qF "$PILOT_HOST" "$STRINGS"; then bad "Worker adresi düz metin: $PILOT_HOST"; fi
for key in GhostlensPilotURL GhostlensPilotSigningKey GhostlensBuildID; do
    if grep -q "$key" "$APP/Contents/Info.plist"; then bad "Info.plist içinde $key var"; fi
done
# Test kancaları: debug'a özel bildirim adları ve yardımcıları pakette olmamalı.
for hook in 'com.arifferarslan.ekranasistani.select' 'com.arifferarslan.ekranasistani.snapshot' 'com.arifferarslan.ekranasistani.dump' 'ghostlens-panel.png' 'ghostlens-settings-'; do
    if grep -qF "$hook" "$STRINGS"; then bad "pakette test kancası var: $hook"; fi
done
# 3) Pakette özel anahtar dosyası yok.
if find "$APP" -name '*.pem' -o -name '*.p12' -o -name '*.key' | grep -q .; then bad "pakette anahtar dosyası var"; fi

if [[ "$fail" == 0 ]]; then echo "Paket doğrulandı: sembol, sır ve imza kontrolleri geçti."; else exit 1; fi
