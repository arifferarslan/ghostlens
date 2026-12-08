#!/usr/bin/env bash
# Canlı siteyi ve öneri ucunu repodaki yayın dosyalarıyla karşılaştırır (deploy sonrası CI'da ve elle koşar).
#   scripts/verify-live.sh               # site + öneri ucu
#   scripts/verify-live.sh --site-only   # yalnız site
#   scripts/verify-live.sh --worker-only # yalnız öneri ucu
# Ortam: SITE_URL (varsayılan https://ghostlens.fulcrax.com), API_URL (varsayılan pilot Worker adresi)
#        RETRIES (varsayılan 10) — Cloudflare'in yeni sürümü dağıtması birkaç saniye sürebilir.
# curl bot olarak sayıldığı için bu denetim indirme istatistiğine yazılmaz.
set -euo pipefail
cd "$(dirname "$0")/.."

SITE_URL="${SITE_URL:-https://ghostlens.fulcrax.com}"
API_URL="${API_URL:-https://ghostlens-pilot.ghostlens-pilot-worker.workers.dev}"
RETRIES="${RETRIES:-10}"
DO_SITE=1; DO_API=1
case "${1:-}" in
    --site-only) DO_API=0 ;;
    --worker-only) DO_SITE=0 ;;
    "") ;;
    *) echo "Bilinmeyen argüman: $1" >&2; exit 2 ;;
esac

fail=0
ok()  { echo "  ✓ $*"; }
bad() { echo "  ✗ $*"; fail=1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
UA="ghostlens-ci-verify (curl)"
version_of() { grep -o '<sparkle:shortVersionString>[^<]*' "$1" 2>/dev/null | cut -d'>' -f2 || echo "okunamadı"; }

# Bir koşul tutana kadar tekrar dener (Cloudflare yayılma gecikmesi).
retry() { local i; for ((i=1; i<=RETRIES; i++)); do "$@" && return 0; sleep 6; done; return 1; }

if [[ "$DO_SITE" == "1" ]]; then
    echo "Site: $SITE_URL"
    want_appcast="$(sha site/public/updates/appcast.xml)"
    appcast_matches() {
        curl -fsS -A "$UA" -H 'cache-control: no-cache' "$SITE_URL/updates/appcast.xml?ci=$RANDOM" -o "$TMP/appcast.xml" \
            && [[ "$(sha "$TMP/appcast.xml")" == "$want_appcast" ]]
    }
    if retry appcast_matches; then
        ok "appcast.xml repodakiyle aynı ($(version_of "$TMP/appcast.xml"))"
    else
        bad "canlı appcast.xml repodakinden farklı (canlı: $(version_of "$TMP/appcast.xml"), repo: $(version_of site/public/updates/appcast.xml))"
    fi

    zip_name="$(basename "$(ls site/public/updates/Ghostlens-*.zip)")"
    if curl -fsS -A "$UA" "$SITE_URL/updates/$zip_name" -o "$TMP/u.zip" \
        && [[ "$(sha "$TMP/u.zip")" == "$(sha "site/public/updates/$zip_name")" ]]; then
        ok "güncelleme paketi $zip_name aynı"
    else
        bad "güncelleme paketi $zip_name canlıda yok ya da farklı"
    fi

    if curl -fsS -A "$UA" "$SITE_URL/download?src=ci-dogrulama" -o "$TMP/g.dmg" \
        && [[ "$(sha "$TMP/g.dmg")" == "$(sha site/public/downloads/Ghostlens.dmg)" ]]; then
        ok "/download DMG'si repodakiyle aynı (install.sh bunu indirir)"
    else
        bad "/download DMG'si repodakinden farklı"
    fi

    if curl -fsS -A "$UA" "$SITE_URL/install.sh" -o "$TMP/install.sh" && cmp -s "$TMP/install.sh" site/public/install.sh; then
        ok "/install.sh aynı"
    else
        bad "/install.sh canlıda yok ya da farklı"
    fi

    # Repoda tutulmayan medya (site/medya.lock) canlıda kilitteki sha256 ile aynı olmalı.
    while read -r path _tag _asset want; do
        if curl -fsS -A "$UA" "$SITE_URL/$path" -o "$TMP/m" && [[ "$(sha "$TMP/m")" == "$want" ]]; then
            ok "/$path aynı"
        else
            bad "/$path canlıda yok ya da medya.lock'takinden farklı"
        fi
    done < <(grep -vE '^\s*(#|$)' site/medya.lock)
fi

if [[ "$DO_API" == "1" ]]; then
    echo "Öneri ucu: $API_URL"
    body="$(curl -sS -A "$UA" -X POST -H 'content-type: application/json' --data '{}' "$API_URL/v1/feedback" || true)"
    [[ "$body" == *invalid_category* ]] && ok "POST /v1/feedback {} → invalid_category" || bad "POST /v1/feedback {} beklenmeyen yanıt: ${body:0:200}"
fi

if [[ "$fail" == "0" ]]; then echo "Canlı doğrulama: TAMAM"; else echo "Canlı doğrulama: BAŞARISIZ"; exit 1; fi
