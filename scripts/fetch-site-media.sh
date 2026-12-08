#!/usr/bin/env bash
# site/medya.lock'taki medya dosyalarını (video vb.) GitHub Release'ten site/public altına indirir ve sha256 ile doğrular.
# Repoda video tutulmaz; CI ve yayın bu betikle dosyaları getirir. Doğru sha'lı dosya zaten varsa indirmez.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="${GHOSTLENS_REPO:-arifferarslan/ghostlens}"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
grep -vE '^\s*(#|$)' site/medya.lock | while read -r path tag asset want; do
    dest="site/public/$path"
    if [[ -f "$dest" && "$(sha "$dest")" == "$want" ]]; then echo "  ✓ $path (yerelde var)"; continue; fi
    mkdir -p "$(dirname "$dest")"
    curl -fsSL "https://github.com/$REPO/releases/download/$tag/$asset" -o "$dest.part" \
        || { echo "HATA: $tag/$asset indirilemedi (Release ve dosya var mı?)" >&2; exit 1; }
    got="$(sha "$dest.part")"
    [[ "$got" == "$want" ]] || { rm -f "$dest.part"; echo "HATA: $path sha256 uyuşmuyor ($got)" >&2; exit 1; }
    mv "$dest.part" "$dest"; echo "  ✓ $path (indirildi)"
done
