#!/usr/bin/env bash
# Release derlemesi alır; build/Ghostlens.app paketini kurar.
# Varsayılan açık kaynak derleme herhangi bir ortam değişkeni, sunucu veya token gerektirmez:
#   ./scripts/build-app.sh
# Özel mühürlü dağıtımlar için (opsiyonel) üç değişken birlikte verilebilir:
#   GHOSTLENS_BUILD_ID=... GHOSTLENS_PILOT_URL=https://... GHOSTLENS_PILOT_SIGNING_KEY=<base64 AÇIK anahtar> ./scripts/build-app.sh
# Uygulama içi güncelleme (opsiyonel):
#   Mühürlü (pilot) dağıtım için:
#     GHOSTLENS_UPDATE_BASE=https://updates.example.com/ghostlens # besleme tabanı; adres <taban>/<build-id>/appcast.xml
#   Standart imzalı (Pro / Release) dağıtım için:
#     GHOSTLENS_FEED_URL=https://updates.example.com/appcast.xml  # Info.plist SUFeedURL
#   İkisi için de:
#     GHOSTLENS_UPDATE_PUBLIC_KEY=<Sparkle EdDSA AÇIK anahtar, base64>
#     GHOSTLENS_BUILD_NUMBER=2                                    # CFBundleVersion; her yayında artmalı
#     GHOSTLENS_SHORT_VERSION=0.1.2                               # CFBundleShortVersionString
# Apple Developer ID ile imzalama (opsiyonel; verilmezse yerel sertifika kullanılır):
#   GHOSTLENS_SIGN_IDENTITY="Developer ID Application: ..."       # Hardened Runtime + timestamp ile imzalar
#   GHOSTLENS_ADHOC_SIGN=1                                        # Başka Mac'lere dağıtım için standart ad-hoc imza (Developer ID yokken)
# Çıktı: build/Ghostlens.app ve (pilot ise) build/Ghostlens-<build-id>.zip
set -euo pipefail
cd "$(dirname "$0")/.."

SEAL_FILE="Sources/EkranAsistani/BuildSeal.swift"
IDENTITY="Ekran Asistani Local"
EXTERNAL_SIGN_IDENTITY="${GHOSTLENS_SIGN_IDENTITY:-}"
ADHOC_SIGN="${GHOSTLENS_ADHOC_SIGN:-0}"
SIGN_DIR="$PWD/.signing"
KEYCHAIN="$SIGN_DIR/ekranasistani.keychain-db"

BUILD_ID="${GHOSTLENS_BUILD_ID:-}"
PILOT_URL="${GHOSTLENS_PILOT_URL:-}"
PILOT_KEY="${GHOSTLENS_PILOT_SIGNING_KEY:-}"
UPDATE_BASE="${GHOSTLENS_UPDATE_BASE:-}"
FEED_URL="${GHOSTLENS_FEED_URL:-}"
UPDATE_KEY="${GHOSTLENS_UPDATE_PUBLIC_KEY:-}"
BUILD_NUMBER="${GHOSTLENS_BUILD_NUMBER:-}"
if [[ -n "$BUILD_NUMBER" && ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "Hata: GHOSTLENS_BUILD_NUMBER yalnız tam sayı olmalı." >&2
    exit 2
fi
SHORT_VERSION="${GHOSTLENS_SHORT_VERSION:-}"
if [[ -n "$SHORT_VERSION" && ! "$SHORT_VERSION" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "Hata: GHOSTLENS_SHORT_VERSION 1, 1.2 ya da 1.2.3 biçiminde olmalı." >&2
    exit 2
fi
if [[ -n "$UPDATE_BASE" && -n "$FEED_URL" ]]; then
    echo "Hata: GHOSTLENS_UPDATE_BASE ve GHOSTLENS_FEED_URL birlikte verilemez." >&2
    exit 2
fi
if [[ -n "$UPDATE_BASE$FEED_URL$UPDATE_KEY" ]]; then
    if [[ ( -z "$UPDATE_BASE" && -z "$FEED_URL" ) || -z "$UPDATE_KEY" ]]; then
        echo "Hata: GHOSTLENS_UPDATE_PUBLIC_KEY ile birlikte GHOSTLENS_UPDATE_BASE veya GHOSTLENS_FEED_URL verilmeli." >&2
        exit 2
    fi
    if [[ -n "$UPDATE_BASE" && ! "$UPDATE_BASE" =~ ^https://[^/?#@[:space:]]+(/[^?#[:space:]]*)?$ ]]; then
        echo "Hata: GHOSTLENS_UPDATE_BASE https:// ile başlayan, sorgusuz bir adres olmalı." >&2
        exit 2
    fi
    if [[ -n "$FEED_URL" && ! "$FEED_URL" =~ ^https://[^/?#@[:space:]]+(/[^#[:space:]]*)?$ ]]; then
        echo "Hata: GHOSTLENS_FEED_URL geçerli bir https:// adresi olmalı." >&2
        exit 2
    fi
    UKEY_LEN="$(python3 -I -c 'import base64,sys; s=sys.argv[1]; print(len(base64.b64decode(s+"="*(-len(s)%4))))' "$UPDATE_KEY" 2>/dev/null || echo 0)"
    if [[ "$UKEY_LEN" != "32" ]]; then
        echo "Hata: GHOSTLENS_UPDATE_PUBLIC_KEY 32 baytlık bir Ed25519 AÇIK anahtar değil (özel anahtar vermeyin)." >&2
        exit 2
    fi
fi
SEALED=0
if [[ -n "$BUILD_ID$PILOT_URL$PILOT_KEY" ]]; then
    if [[ -z "$BUILD_ID" || -z "$PILOT_URL" || -z "$PILOT_KEY" ]]; then
        echo "Hata: GHOSTLENS_BUILD_ID, GHOSTLENS_PILOT_URL ve GHOSTLENS_PILOT_SIGNING_KEY birlikte verilmeli." >&2
        exit 2
    fi
    if [[ ! "$BUILD_ID" =~ ^[A-Za-z0-9._-]{1,200}$ || "$BUILD_ID" == "dev" ]]; then
        echo "Hata: GHOSTLENS_BUILD_ID yalnız harf/rakam/./-/_ içermeli ve 'dev' olmamalı (ör. pilot-1)." >&2
        exit 2
    fi
    # Yalnız AÇIK anahtar girer: 32 bayt ham ya da 44 bayt SPKI. 48 baytlık PKCS#8 özel anahtarı reddedilir.
    KEY_LEN="$(python3 -I -c 'import base64,sys; s=sys.argv[1].replace("-","+").replace("_","/"); print(len(base64.b64decode(s+"="*(-len(s)%4))))' "$PILOT_KEY" 2>/dev/null || echo 0)"
    if [[ "$KEY_LEN" != "32" && "$KEY_LEN" != "44" ]]; then
        echo "Hata: GHOSTLENS_PILOT_SIGNING_KEY bir Ed25519 AÇIK anahtar değil (özel anahtar vermeyin)." >&2
        exit 2
    fi
    SEALED=1
elif [[ -n "$UPDATE_BASE" ]]; then
    echo "Hata: güncelleme ayarları yalnız pilot (mühürlü) paketle birlikte verilir." >&2
    exit 2
fi

if [[ -n "$EXTERNAL_SIGN_IDENTITY" ]]; then
    CERT_HASH="$(security find-certificate -c "$EXTERNAL_SIGN_IDENTITY" -Z 2>/dev/null | awk '/SHA-1 hash:/ {print tolower($3); exit}')"
    if [[ "$SEALED" == 1 && ! "$CERT_HASH" =~ ^[0-9a-f]{40}$ ]]; then
        echo "Hata: GHOSTLENS_SIGN_IDENTITY sertifikası parmak izi okunamadı: $EXTERNAL_SIGN_IDENTITY" >&2
        exit 1
    fi
elif [[ "$ADHOC_SIGN" == "1" ]]; then
    if [[ "$SEALED" == 1 ]]; then
        echo "Hata: mühürlü (pilot) derlemede GHOSTLENS_ADHOC_SIGN=1 kullanılamaz." >&2
        exit 2
    fi
    CERT_HASH=""
else
    # Yerel, kendinden imzalı sertifikayla imzala. Ad-hoc imzada her derleme yeni bir kimlik
    # sayıldığı için macOS verilen izinleri unutuyordu; sabit sertifikayla izinler derlemeler arasında kalır.
    # Sertifika projeye özel bir keychain dosyasında durur (.signing/, git'e girmez),
    # kullanıcının login keychain'ine dokunulmaz.
    if [[ ! -f "$KEYCHAIN" ]]; then
        mkdir -p "$SIGN_DIR"
        openssl rand -hex 16 > "$SIGN_DIR/keychain-pass"
        chmod 600 "$SIGN_DIR/keychain-pass"
        cat > "$SIGN_DIR/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $IDENTITY
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
        openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
            -keyout "$SIGN_DIR/key.pem" -out "$SIGN_DIR/cert.pem" -config "$SIGN_DIR/cert.cnf" 2>/dev/null
        # OpenSSL 3 için -legacy gerekir; LibreSSL bu seçeneği tanımaz.
        openssl pkcs12 -export -legacy -inkey "$SIGN_DIR/key.pem" -in "$SIGN_DIR/cert.pem" \
            -out "$SIGN_DIR/cert.p12" -passout pass:ekas 2>/dev/null \
          || openssl pkcs12 -export -inkey "$SIGN_DIR/key.pem" -in "$SIGN_DIR/cert.pem" \
            -out "$SIGN_DIR/cert.p12" -passout pass:ekas
        security create-keychain -p "$(cat "$SIGN_DIR/keychain-pass")" "$KEYCHAIN"
        security set-keychain-settings "$KEYCHAIN"
        security import "$SIGN_DIR/cert.p12" -k "$KEYCHAIN" -P ekas -T /usr/bin/codesign >/dev/null
        security set-key-partition-list -S apple-tool:,apple: -s \
            -k "$(cat "$SIGN_DIR/keychain-pass")" "$KEYCHAIN" >/dev/null
        rm -f "$SIGN_DIR/key.pem" "$SIGN_DIR/cert.p12"
    fi
    security unlock-keychain -p "$(cat "$SIGN_DIR/keychain-pass")" "$KEYCHAIN"
    HASH="$(security find-identity -p codesigning "$KEYCHAIN" | awk '/"'"$IDENTITY"'"/ {print $2; exit}')"

    CERT_HASH="$(security find-certificate -c "$IDENTITY" -Z "$KEYCHAIN" | awk '/SHA-1 hash:/ {print tolower($3); exit}')"
    if [[ ! "$CERT_HASH" =~ ^[0-9a-f]{40}$ ]]; then
        echo "Hata: imza sertifikası parmak izi okunamadı." >&2
        exit 1
    fi
fi

# Mühür: Worker adresi, açık anahtar, build kimliği ve sertifika parmak izi Info.plist'e değil
# çalıştırılabilir dosyaya girer ve her derlemede rastgele anahtarla maskelenir.
SEAL_BACKUP="$(mktemp)"
cp "$SEAL_FILE" "$SEAL_BACKUP"
restore_seal() { cp "$SEAL_BACKUP" "$SEAL_FILE"; }
if [[ "$SEALED" == 1 ]]; then
    trap 'restore_seal; rm -f "$SEAL_BACKUP"' EXIT
    GL_UPDATE="$UPDATE_BASE" GL_URL="$PILOT_URL" GL_KEY="$PILOT_KEY" GL_BUILD="$BUILD_ID" GL_CERT="$CERT_HASH" python3 -I - "$SEAL_FILE" <<'PY'
import json, os, secrets, sys
values = {"url": os.environ["GL_URL"], "signingKey": os.environ["GL_KEY"],
          "buildID": os.environ["GL_BUILD"], "certHash": os.environ["GL_CERT"]}
if os.environ.get("GL_UPDATE"):
    values["updateBase"] = os.environ["GL_UPDATE"]
raw = json.dumps(values, separators=(",", ":")).encode()
mask = secrets.token_bytes(32)
blob = bytes(b ^ mask[i % len(mask)] for i, b in enumerate(raw))
fmt = lambda data: "[" + ", ".join(str(b) for b in data) + "]"
src = open(sys.argv[1]).read()
src = src.replace("static let mask: [UInt8] = []", "static let mask: [UInt8] = " + fmt(mask), 1)
src = src.replace("static let blob: [UInt8] = []", "static let blob: [UInt8] = " + fmt(blob), 1)
open(sys.argv[1], "w").write(src)
PY
fi

# Debug sembolleri üretme (-gnone); derleme sonrası kalanları da sök.
swift build -c release -Xswiftc -gnone
BIN="$(swift build -c release -Xswiftc -gnone --show-bin-path)/EkranAsistani"
restore_seal
rm -f "$SEAL_BACKUP"
trap - EXIT

APP="build/Ghostlens.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/EkranAsistani"
strip -S -x "$APP/Contents/MacOS/EkranAsistani"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -n "$BUILD_NUMBER" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi
if [[ -n "$SHORT_VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $SHORT_VERSION" "$APP/Contents/Info.plist"
fi
if [[ -n "$FEED_URL" ]]; then
    /usr/libexec/PlistBuddy -c "Add :SUFeedURL string $FEED_URL" "$APP/Contents/Info.plist"
fi
if [[ -n "$UPDATE_KEY" ]]; then
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $UPDATE_KEY" "$APP/Contents/Info.plist"
fi

# Sparkle.framework'ü pakete göm ve çalıştırılabilir dosyaya Frameworks arama yolunu ekle.
BIN_DIR="$(dirname "$BIN")"
SPARKLE_SRC="$BIN_DIR/Sparkle.framework"
if [[ ! -d "$SPARKLE_SRC" ]]; then
    SPARKLE_SRC="$(find .build -type d -name Sparkle.framework -path '*macos*' -not -path '*/Sparkle.framework/*' | head -1)"
fi
[[ -d "$SPARKLE_SRC" ]] || { echo "Hata: Sparkle.framework bulunamadı." >&2; exit 1; }
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE_SRC" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/EkranAsistani" 2>/dev/null || true
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
if [[ -n "$EXTERNAL_SIGN_IDENTITY" ]]; then
    # Apple Developer ID / kurumsal sertifika: Hardened Runtime + güvenli zaman damgası (Notarization uyumlu).
    for nested in "$SPARKLE_FW/XPCServices/Installer.xpc" "$SPARKLE_FW/XPCServices/Downloader.xpc" \
                  "$SPARKLE_FW/Autoupdate" "$SPARKLE_FW/Updater.app"; do
        [[ -e "$nested" ]] && codesign --force --options runtime --timestamp --sign "$EXTERNAL_SIGN_IDENTITY" "$nested"
    done
    codesign --force --options runtime --timestamp --sign "$EXTERNAL_SIGN_IDENTITY" "$APP/Contents/Frameworks/Sparkle.framework"
    codesign --force --options runtime --timestamp --sign "$EXTERNAL_SIGN_IDENTITY" \
        --identifier com.arifferarslan.ekranasistani "$APP"
elif [[ "$ADHOC_SIGN" == "1" ]]; then
    # Başka Mac'lere herkese açık dağıtım (Developer ID olmadan):
    # Yerel kendinden imzalı (.signing) sertifika başka Mac'lerde güvenilir olmadığından
    # macOS TCC (Erişilebilirlik/Ekran Kaydı) CSSMERR_TP_NOT_TRUSTED ile izni reddeder.
    # Standart ad-hoc imza tüm Mac'lerde geçerli sayılır; Sparkle güncelleme bütünlüğü EdDSA ile sağlanır.
    for nested in "$SPARKLE_FW/XPCServices/Installer.xpc" "$SPARKLE_FW/XPCServices/Downloader.xpc" \
                  "$SPARKLE_FW/Autoupdate" "$SPARKLE_FW/Updater.app"; do
        [[ -e "$nested" ]] && codesign --force --sign - "$nested"
    done
    codesign --force --sign - "$APP/Contents/Frameworks/Sparkle.framework"
    codesign --force --sign - --identifier com.arifferarslan.ekranasistani "$APP"
else
    HASH="$(security find-identity -p codesigning "$KEYCHAIN" | awk '/"'"$IDENTITY"'"/ {print $2; exit}')"
    CERT_HASH_SIGN="$HASH"

    # codesign kimliği yalnızca arama listesindeki keychain'lerde bulur. Listeye geçici ekle,
    # imzadan sonra (hata olsa bile) eski hâline döndür.
    ORIG_KEYCHAINS=()
    while IFS= read -r line; do
        line="${line#"${line%%[![:space:]]*}"}"; line="${line#\"}"; line="${line%\"}"
        [[ -n "$line" ]] && ORIG_KEYCHAINS+=("$line")
    done < <(security list-keychains -d user)
    restore_keychains() { security list-keychains -d user -s "${ORIG_KEYCHAINS[@]}"; }
    trap restore_keychains EXIT
    security list-keychains -d user -s "${ORIG_KEYCHAINS[@]}" "$KEYCHAIN"
    # Sparkle bileşenleri içten dışa, aynı sertifikayla imzalanır (güncelleme sonrası da aynı kimlik).
    for nested in "$SPARKLE_FW/XPCServices/Installer.xpc" "$SPARKLE_FW/XPCServices/Downloader.xpc" \
                  "$SPARKLE_FW/Autoupdate" "$SPARKLE_FW/Updater.app"; do
        [[ -e "$nested" ]] && codesign --force --options runtime --sign "$CERT_HASH_SIGN" --keychain "$KEYCHAIN" "$nested"
    done
    codesign --force --sign "$CERT_HASH_SIGN" --keychain "$KEYCHAIN" "$APP/Contents/Frameworks/Sparkle.framework"
    codesign --force --sign "$CERT_HASH_SIGN" --keychain "$KEYCHAIN" \
        --identifier com.arifferarslan.ekranasistani "$APP"
    restore_keychains
    trap - EXIT
fi

codesign --verify --strict --deep "$APP"
if [[ "$SEALED" == 1 ]]; then
    "$APP/Contents/MacOS/EkranAsistani" --integrity-check
    ZIP="build/Ghostlens-$BUILD_ID.zip"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    scripts/verify-package.sh "$ZIP"
    echo "Dağıtım paketi: $ZIP"
fi

echo "Hazır: $APP"
echo "Çalıştır: open \"$APP\""
