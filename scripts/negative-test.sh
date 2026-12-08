#!/usr/bin/env bash
# Negatif sertleştirme testi: değiştirilmiş paketin bütünlük kontrolünde reddedildiğini gösterir.
# Önce pilot paketini üret (scripts/build-app.sh), sonra: scripts/negative-test.sh [build/Ghostlens.app]
#
# Senaryolar:
#   1. Normal imzalı paket                           -> kabul (exit 0)
#   2. Çalıştırılabilir dosya değişti + yeniden ad-hoc imzalandı -> red
#   3. Çalıştırılabilir dosya değişti, imza bozuk    -> red
#   4. Info.plist düzenlendi (imza bozuk)            -> red
#   5. Info.plist düzenlendi + yeniden ad-hoc imzalandı -> red
#   6. Yanlış build kimliği, geçersiz/başka imzalı erişim belgesi, bütünlük guard'ı -> birim testleri
#   7. Token'ın bağlı olduğu build dışındaki build -> Worker testi (build_mismatch)
set -uo pipefail
cd "$(dirname "$0")/.."
APP="${1:-build/Ghostlens.app}"
[[ -d "$APP" ]] || { echo "Paket yok: $APP (önce scripts/build-app.sh)" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fails=0
pass() { echo "GEÇTİ    $1"; }
fail() { echo "BAŞARISIZ $1" >&2; fails=$((fails + 1)); }

# Pakette `--integrity-check` sonucu: 0 = kabul, diğerleri = red (3) ya da sistem tarafından öldürüldü.
check() { "$1/Contents/MacOS/EkranAsistani" --integrity-check >"$WORK/out.txt" 2>&1; echo $?; }
expect_rejected() {
    local name="$1" app="$2" code
    code="$(check "$app")"
    if [[ "$code" != "0" ]] && ! grep -q "integrity: ok" "$WORK/out.txt"; then pass "$name reddedildi (çıkış $code)"
    else fail "$name KABUL EDİLDİ"; fi
}
fresh() { rm -rf "$WORK/app"; mkdir -p "$WORK/app"; ditto "$APP" "$WORK/app/Ghostlens.app"; echo "$WORK/app/Ghostlens.app"; }
patch_binary() {
    python3 -I - "$1/Contents/MacOS/EkranAsistani" <<'PY'
import sys
path = sys.argv[1]
data = bytearray(open(path, "rb").read())
i = len(data) // 2
data[i] ^= 0xFF
open(path, "wb").write(data)
PY
}

# 1. Normal paket
if [[ "$(check "$APP")" == "0" ]] && grep -q "integrity: ok" "$WORK/out.txt"; then pass "normal imzalı paket kabul edildi"
else fail "normal paket reddedildi: $(cat "$WORK/out.txt")"; fi

# 2. Değiştirilmiş yürütülebilir + yeniden ad-hoc imza
A="$(fresh)"; patch_binary "$A"; codesign --force --sign - "$A" 2>/dev/null
expect_rejected "değiştirilmiş + yeniden imzalanmış çalıştırılabilir" "$A"

# 3. Değiştirilmiş yürütülebilir, imza bozuk
A="$(fresh)"; patch_binary "$A"
expect_rejected "değiştirilmiş çalıştırılabilir (imza bozuk)" "$A"

# 4. Info.plist düzenlendi
A="$(fresh)"; plutil -replace CFBundleVersion -string 999 "$A/Contents/Info.plist"
expect_rejected "düzenlenmiş Info.plist (imza bozuk)" "$A"

# 5. Info.plist düzenlendi + yeniden ad-hoc imza
A="$(fresh)"; plutil -replace CFBundleVersion -string 999 "$A/Contents/Info.plist"; codesign --force --sign - "$A" 2>/dev/null
expect_rejected "düzenlenmiş Info.plist + yeniden imza" "$A"

# 6. Yanlış build kimliği, geçersiz belge ve guard senaryoları (Swift birim testleri)
if swift test --filter 'WrongBuildDocumentTests|IntegrityGuardTests|AccessVerifierTests|BuildSealTests' >"$WORK/swift.txt" 2>&1; then
    pass "yanlış build kimliği, geçersiz belge ve guard testleri"
else fail "Swift negatif testleri: $(tail -5 "$WORK/swift.txt")"; fi

# 7. Başka build'e ait token (Worker)
if (cd Worker && npm test --silent >"$WORK/worker.txt" 2>&1); then pass "Worker build_mismatch testleri"
else fail "Worker testleri: $(tail -5 "$WORK/worker.txt")"; fi

if [[ "$fails" == 0 ]]; then echo "Tüm negatif senaryolar beklendiği gibi."; else echo "$fails senaryo başarısız." >&2; exit 1; fi
