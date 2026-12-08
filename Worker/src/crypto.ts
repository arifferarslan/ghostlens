import { ApiError } from "./util";

const encoder = new TextEncoder();

/** Byte dizisini base64url (dolgusuz) metne çevirir. */
export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

/** base64 ve base64url girdilerini kabul edip byte dizisine çevirir. */
export function decodeBase64(value: string): Uint8Array {
  const cleaned = value
    .replace(/\s+/g, "")
    .replace(/-/g, "+")
    .replace(/_/g, "/");
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(cleaned) || cleaned.length % 4 === 1) {
    throw new Error("geçersiz base64");
  }
  const padded = cleaned + "=".repeat((4 - (cleaned.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

export async function sha256Hex(input: string | Uint8Array): Promise<string> {
  const data = typeof input === "string" ? encoder.encode(input) : input;
  const digest = await crypto.subtle.digest("SHA-256", data as BufferSource);
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

/** Rastgele değer üretir: <prefix><base64url(bytes)>. */
export function randomValue(prefix: string, byteLength: number): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return `${prefix}${base64UrlEncode(bytes)}`;
}

/** 32 byte ham Ed25519 anahtarını SPKI DER'e saran sabit önek. */
const ED25519_SPKI_PREFIX = Uint8Array.from([
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
]);

/**
 * Cihaz açık anahtarını doğrular ve kayıt için SPKI DER (base64url) biçimine
 * normalize eder.
 *
 * Kabul edilen girdiler:
 *   - 32 byte ham anahtar (CryptoKit `rawRepresentation`), base64url
 *   - DER SPKI (44 byte), base64 veya base64url
 *
 * Böylece Swift tarafı DER sarmalamak zorunda kalmaz; sunucu her iki biçimi
 * aynı kayda indirger.
 */
export async function normalizeDevicePublicKey(
  pubkey: string,
): Promise<string> {
  let der: Uint8Array;
  try {
    der = decodeBase64(pubkey);
  } catch {
    throw new ApiError(
      400,
      "invalid_device_pubkey",
      "device_pubkey base64 veya base64url olmalı",
    );
  }

  let spki: Uint8Array;
  if (der.byteLength === 32) {
    spki = new Uint8Array(ED25519_SPKI_PREFIX.length + der.byteLength);
    spki.set(ED25519_SPKI_PREFIX, 0);
    spki.set(der, ED25519_SPKI_PREFIX.length);
  } else {
    spki = der;
  }

  try {
    await crypto.subtle.importKey(
      "spki",
      spki as BufferSource,
      { name: "Ed25519" },
      false,
      ["verify"],
    );
  } catch {
    throw new ApiError(
      400,
      "invalid_device_pubkey",
      "device_pubkey geçerli bir Ed25519 anahtarı değil",
    );
  }
  return base64UrlEncode(spki);
}

/** Normalize edilmiş (SPKI DER) açık anahtarı içe aktarır. */
export async function importDeviceKey(pubkey: string): Promise<CryptoKey> {
  const der = decodeBase64(pubkey);
  return crypto.subtle.importKey(
    "spki",
    der as BufferSource,
    { name: "Ed25519" },
    false,
    ["verify"],
  );
}

/**
 * Cihaz imzasını doğrular. İmza, nonce metninin UTF-8 byte'ları üzerindedir.
 * Herhangi bir biçim/anahtar hatasında false döner (çağıran 401 üretir).
 */
export async function verifyDeviceSignature(
  pubkey: string,
  data: Uint8Array,
  signature: string,
): Promise<boolean> {
  try {
    const key = await importDeviceKey(pubkey);
    const signatureBytes = decodeBase64(signature);
    if (signatureBytes.byteLength !== 64) return false;
    return await crypto.subtle.verify(
      { name: "Ed25519" },
      key,
      signatureBytes as BufferSource,
      data as BufferSource,
    );
  } catch {
    return false;
  }
}

/**
 * Erişim belgesini SIGNING_KEY (PKCS#8 DER, base64) ile imzalar.
 * Anahtar yoksa/bozuksa çağıran 500 signing_key_* hatası üretir.
 */
export async function signPayload(
  privateKey: string,
  data: Uint8Array,
): Promise<Uint8Array> {
  const der = decodeBase64(privateKey);
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der as BufferSource,
    { name: "Ed25519" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "Ed25519" },
    key,
    data as BufferSource,
  );
  return new Uint8Array(signature);
}

/**
 * Cihaz parmak izi: Ed25519 SPKI DER byte'larının SHA-256'sı.
 * Sunucu tarafında türetilir; istemcinin bildirdiği değere güvenilmez.
 */
export async function deviceFingerprint(pubkey: string): Promise<string> {
  return `ed25519:${await sha256Hex(decodeBase64(pubkey))}`;
}
