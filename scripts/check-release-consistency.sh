#!/usr/bin/env bash
# Repodaki yayın dosyalarının aynı sürümü gösterdiğini denetler (CI'da ve release.sh sonunda koşar):
#   site/public/updates/appcast.xml  ↔  site/public/updates/Ghostlens-<build>.zip  ↔  site/public/downloads/Ghostlens.dmg
#
# Kullanım:
#   scripts/check-release-consistency.sh                 # repo içi denetim
#   scripts/check-release-consistency.sh --expect 0.2.5  # ayrıca sürüm bu olmalı (etiket denetimi)
#
# DMG içindeki Info.plist yalnız macOS'ta (hdiutil) okunur; Linux'ta DMG için yalnız varlığı denetlenir.
# Çıkış kodu 0 değilse yayın tutarsızdır: appcast ile DMG ayrışmış demektir, birleştirme/yayın yapılmaz.
set -euo pipefail
cd "$(dirname "$0")/.."

EXPECT=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --expect) EXPECT="${2:-}"; shift 2 ;;
        *) echo "Bilinmeyen argüman: $1" >&2; exit 2 ;;
    esac
done

DMG="site/public/downloads/Ghostlens.dmg"
DMG_PLIST=""
MNT=""
cleanup() { if [[ -n "$MNT" ]]; then hdiutil detach "$MNT" -quiet || true; rmdir "$MNT" 2>/dev/null || true; fi; }
trap cleanup EXIT

if [[ "$(uname -s)" == "Darwin" && -f "$DMG" ]]; then
    MNT="$(mktemp -d)"
    hdiutil attach -nobrowse -readonly -noverify -mountpoint "$MNT" "$DMG" -quiet
    DMG_PLIST="$MNT/Ghostlens.app/Contents/Info.plist"
    [[ -f "$DMG_PLIST" ]] || { echo "HATA: DMG içinde Ghostlens.app/Contents/Info.plist yok." >&2; exit 1; }
fi

python3 -I - "$EXPECT" "$DMG" "$DMG_PLIST" <<'PY'
import glob, os, plistlib, re, sys, xml.etree.ElementTree as ET, zipfile

expect, dmg, dmg_plist = sys.argv[1:4]
SP = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
BASE = "https://ghostlens.fulcrax.com/updates"
UPD = "site/public/updates"
errors, notes = [], []

def err(msg): errors.append(msg)

root = ET.parse(f"{UPD}/appcast.xml").getroot()
items = root.findall("./channel/item")
if len(items) != 1:
    print(f"Yayın dosyaları TUTARSIZ:\n  ✗ appcast.xml tam bir <item> içermeli (bulunan: {len(items)})")
    sys.exit(1)
item = items[0]
short = (item.findtext(SP + "shortVersionString") or "").strip()
build = (item.findtext(SP + "version") or "").strip()
notes_link = (item.findtext(SP + "releaseNotesLink") or "").strip()
enc = item.find("enclosure")
url = enc.get("url", "") if enc is not None else ""
length = int(enc.get("length", "0")) if enc is not None else 0
sig = enc.get(SP + "edSignature", "") if enc is not None else ""

if not re.fullmatch(r"\d+\.\d+\.\d+", short): err(f"appcast shortVersionString geçersiz: {short!r}")
if not build.isdigit(): err(f"appcast version (build) geçersiz: {build!r}")
if expect and short != expect: err(f"sürüm {expect} bekleniyordu, appcast {short} diyor")
if url != f"{BASE}/Ghostlens-{build}.zip": err(f"enclosure url beklenenden farklı: {url}")
if notes_link != f"{BASE}/notes-{build}.html": err(f"releaseNotesLink beklenenden farklı: {notes_link}")
if not sig: err("enclosure sparkle:edSignature boş (imzasız paket yayımlanmaz)")

zip_path = f"{UPD}/Ghostlens-{build}.zip"
zips = sorted(glob.glob(f"{UPD}/Ghostlens-*.zip"))
if zips != [zip_path]: err(f"updates/ içinde yalnız {zip_path} olmalı, bulunan: {zips}")
if not os.path.isfile(f"{UPD}/notes-{build}.html"): err(f"notes-{build}.html yok")

def check_plist(pl, where):
    s, b = pl.get("CFBundleShortVersionString"), pl.get("CFBundleVersion")
    if (s, b) != (short, build):
        err(f"{where}: {s} (build {b}) ≠ appcast {short} (build {build})")
    else:
        notes.append(f"{where}: {s} (build {b})")

if os.path.isfile(zip_path):
    if os.path.getsize(zip_path) != length:
        err(f"zip boyutu {os.path.getsize(zip_path)} ≠ appcast length {length}")
    with zipfile.ZipFile(zip_path) as z:
        check_plist(plistlib.loads(z.read("Ghostlens.app/Contents/Info.plist")), "güncelleme zip'i")
else:
    err(f"{zip_path} yok")

if not os.path.isfile(dmg):
    err(f"{dmg} yok")
elif dmg_plist:
    with open(dmg_plist, "rb") as f:
        check_plist(plistlib.load(f), "kurulum DMG'si")
else:
    notes.append("kurulum DMG'si: var (içerik denetimi yalnız macOS'ta)")

# install.sh ve site Worker'ı aynı DMG'yi göstermeli.
inst = open("site/public/install.sh", encoding="utf-8").read()
if "https://ghostlens.fulcrax.com/download" not in inst: err("install.sh asıl indirme adresini (…/download) içermiyor")
worker = open("site/src/worker.js", encoding="utf-8").read()
if 'DMG_ASSET_PATH = "/downloads/Ghostlens.dmg"' not in worker: err("site/src/worker.js DMG yolu /downloads/Ghostlens.dmg değil")

# Kaynak Info.plist ayrışırsa uyar (build-app.sh sürümü ortam değişkeniyle ezer; bilgilendirme amaçlı).
with open("Resources/Info.plist", "rb") as f:
    src = plistlib.load(f)
if (src.get("CFBundleShortVersionString"), src.get("CFBundleVersion")) != (short, build):
    print(f"UYARI: Resources/Info.plist {src.get('CFBundleShortVersionString')} (build {src.get('CFBundleVersion')}) "
          f"≠ appcast {short} (build {build}); sürüm commit'inde eşitle.")

if errors:
    print("Yayın dosyaları TUTARSIZ:")
    for e in errors: print("  ✗", e)
    sys.exit(1)
print(f"Tutarlı: appcast {short} (build {build})")
for n in notes: print("  ✓", n)
PY
