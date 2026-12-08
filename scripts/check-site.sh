#!/usr/bin/env bash
# Sitenin statik denetimi (CI'da PR'da koşar): JS sözdizimi, install.sh sözdizimi,
# HTML'deki yerel bağlantıların site/public içinde var olması, og görseli ve wrangler yapılandırması.
set -euo pipefail
cd "$(dirname "$0")/.."

node --check site/src/worker.js
node --check site/public/main.js
bash -n site/public/install.sh

python3 -I - <<'PY'
import json, os, re, sys

root = "site/public"
# Worker'ın kendisinin yanıtladığı yollar (dosya olarak bulunmaları gerekmez).
cfg = open("site/wrangler.jsonc", encoding="utf-8").read()
cfg = re.sub(r"^\s*//.*$", "", cfg, flags=re.M)
routes = set(json.loads(cfg)["assets"]["run_worker_first"])

missing = []
for name in sorted(os.listdir(root)):
    if not name.endswith(".html"):
        continue
    html = open(os.path.join(root, name), encoding="utf-8").read()
    refs = re.findall(r'(?:href|src)="([^"#?]+)', html)
    # og:image gibi tam adresli kendi dosyalarımız da sitede bulunmalı.
    refs += [u[len("https://ghostlens.fulcrax.com"):] for u in re.findall(r'content="(https://ghostlens\.fulcrax\.com/[^"#?]+)', html)]
    for ref in refs:
        if re.match(r"^(https?:|mailto:|data:|tel:|javascript:)", ref):
            continue
        if ref in routes or ref.rstrip("/") in routes or ref == "/":
            continue
        path = os.path.join(root, ref.lstrip("/"))
        if not os.path.exists(path):
            missing.append(f"{name}: {ref}")
for m in missing:
    print("  ✗ eksik dosya:", m)
if missing:
    sys.exit(1)
print("Site statik denetimi: TAMAM")
PY
