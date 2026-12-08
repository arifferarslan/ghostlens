import {
  COORDINATOR_NAME,
  type PilotCoordinatorRpc,
} from "./coordinator";
import {
  base64UrlEncode,
  deviceFingerprint,
  normalizeDevicePublicKey,
  randomValue,
  sha256Hex,
  signPayload,
} from "./crypto";
import { handleFeedback } from "./feedback";
import { handleDownload, handleUpdates } from "./updates";
import { getLastSeenSafely, listTokensSafely } from "./store";
import type { AccessDocument, Env, TokenRecord } from "./types";
import {
  ApiError,
  constantTimeEqual,
  effectiveStatus,
  errorResponse,
  jsonResponse,
  methodNotAllowed,
  nowIso,
  optionalInteger,
  optionalString,
  readJsonObject,
  requireString,
} from "./util";

const WORKER_VERSION = "0.1.0";
const MAX_ACCESS_TTL_SECONDS = 24 * 60 * 60;
const DEFAULT_ACCESS_TTL_SECONDS = MAX_ACCESS_TTL_SECONDS;
const MAX_ADMIN_TOKEN_TTL_SECONDS = 10 * 365 * 24 * 60 * 60;

const encoder = new TextEncoder();

function requireAdmin(request: Request, env: Env): void {
  if (!env.ADMIN_TOKEN) {
    throw new ApiError(
      500,
      "admin_token_not_configured",
      "ADMIN_TOKEN secret'ı tanımlı değil",
    );
  }
  const header = request.headers.get("authorization") ?? "";
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match || !constantTimeEqual(match[1], env.ADMIN_TOKEN)) {
    throw new ApiError(401, "unauthorized", "Geçerli yönetim token'ı gerekli");
  }
}

/**
 * Güvenlik durumunu değiştiren işlemler tek bir Durable Object örneğinde
 * çalışır; böylece KV'de CAS olmadan da kayıt, iptal, sıfırlama ve nonce
 * tüketimi yarışa girmez.
 */
function coordinator(env: Env): PilotCoordinatorRpc {
  const stub = env.PILOT_COORDINATOR.getByName(COORDINATOR_NAME);
  return stub as unknown as PilotCoordinatorRpc;
}

function unexpected(error: never): never {
  throw new ApiError(
    500,
    "internal_error",
    `Beklenmeyen durum: ${String(error)}`,
  );
}

async function handleHealth(env: Env): Promise<Response> {
  let kv: "ok" | "error" = "ok";
  try {
    await env.PILOT_ACCESS.get("health:probe");
  } catch {
    kv = "error";
  }
  return jsonResponse(
    {
      status: kv === "ok" ? "ok" : "degraded",
      version: env.PILOT_VERSION ?? WORKER_VERSION,
      kv,
      admin_token_configured: Boolean(env.ADMIN_TOKEN),
      signing_key_configured: Boolean(env.SIGNING_KEY),
      now: nowIso(),
    },
    kv === "ok" ? 200 : 503,
  );
}

async function handleEnroll(request: Request, env: Env): Promise<Response> {
  const body = await readJsonObject(request);
  const plainToken = requireString(body, "token", 512);
  const pubkey = await normalizeDevicePublicKey(
    requireString(body, "device_pubkey", 4096),
  );

  const hash = await sha256Hex(plainToken);
  const fingerprint = await deviceFingerprint(pubkey);
  const outcome = await coordinator(env).enroll(hash, pubkey, fingerprint);

  if (!outcome.ok) {
    switch (outcome.error) {
      case "invalid_token":
        throw new ApiError(401, "invalid_token", "Token bulunamadı");
      case "token_revoked":
        throw new ApiError(403, "token_revoked", "Token iptal edilmiş");
      case "token_expired":
        throw new ApiError(403, "token_expired", "Token süresi dolmuş");
      case "device_already_bound":
        throw new ApiError(
          409,
          "device_already_bound",
          "Token başka bir cihaza bağlı; önce yönetici cihazı sıfırlamalı",
        );
      default:
        return unexpected(outcome.error);
    }
  }

  return jsonResponse({
    ok: true,
    already_bound: outcome.already_bound,
    token_id: outcome.token_id,
    device_fingerprint: outcome.device_fingerprint,
    bound_at: outcome.bound_at,
  });
}

async function handleChallenge(request: Request, env: Env): Promise<Response> {
  const body = await readJsonObject(request);
  const plainToken = requireString(body, "token", 512);
  const pubkey = await normalizeDevicePublicKey(
    requireString(body, "device_pubkey", 4096),
  );

  const hash = await sha256Hex(plainToken);
  const outcome = await coordinator(env).challenge(hash, pubkey);

  if (!outcome.ok) {
    switch (outcome.error) {
      case "invalid_token":
        throw new ApiError(401, "invalid_token", "Token bulunamadı");
      case "token_revoked":
        throw new ApiError(403, "token_revoked", "Token iptal edilmiş");
      case "token_expired":
        throw new ApiError(403, "token_expired", "Token süresi dolmuş");
      case "device_not_enrolled":
        throw new ApiError(
          403,
          "device_not_enrolled",
          "Token henüz bir cihaza bağlanmamış",
        );
      case "device_mismatch":
        throw new ApiError(403, "device_mismatch", "Cihaz token'a bağlı değil");
      default:
        return unexpected(outcome.error);
    }
  }

  return jsonResponse({
    nonce: outcome.nonce,
    expires_in: outcome.expires_in,
  });
}

async function handleVerify(request: Request, env: Env): Promise<Response> {
  const body = await readJsonObject(request);
  const nonce = requireString(body, "nonce", 512);
  const signature = requireString(body, "signature", 4096);
  const buildId = optionalString(body, "build_id", 200);
  const ttlSeconds =
    optionalInteger(body, "ttl_seconds", 1, MAX_ACCESS_TTL_SECONDS) ??
    DEFAULT_ACCESS_TTL_SECONDS;

  if (!env.SIGNING_KEY) {
    throw new ApiError(
      500,
      "signing_key_missing",
      "SIGNING_KEY secret'ı tanımlı değil",
    );
  }

  const prepared = await coordinator(env).prepareVerify(
    nonce,
    signature,
    buildId,
  );
  if (!prepared.ok) {
    switch (prepared.error) {
      case "nonce_not_found":
        throw new ApiError(
          401,
          "nonce_not_found",
          "Nonce bulunamadı, süresi dolmuş ya da daha önce kullanılmış",
        );
      case "invalid_signature":
        throw new ApiError(401, "invalid_signature", "Cihaz imzası geçersiz");
      case "invalid_token":
        throw new ApiError(401, "invalid_token", "Token bulunamadı");
      case "token_revoked":
        throw new ApiError(403, "token_revoked", "Token iptal edilmiş");
      case "token_expired":
        throw new ApiError(403, "token_expired", "Token süresi dolmuş");
      case "device_mismatch":
        throw new ApiError(
          403,
          "device_mismatch",
          "Cihaz bağlantısı sıfırlanmış ya da değişmiş",
        );
      case "build_mismatch":
        throw new ApiError(
          403,
          "build_mismatch",
          "Build kimliği token'a bağlı build ile eşleşmiyor",
        );
      default:
        return unexpected(prepared.error);
    }
  }

  const now = new Date();
  const document: AccessDocument = {
    sub: prepared.token_id,
    device_fingerprint: prepared.device_fingerprint,
    ...(buildId ? { build_id: buildId } : {}),
    issued_at: now.toISOString(),
    expires_at: new Date(now.getTime() + ttlSeconds * 1000).toISOString(),
  };
  const payload = encoder.encode(JSON.stringify(document));

  let documentSignature: Uint8Array;
  try {
    documentSignature = await signPayload(env.SIGNING_KEY, payload);
  } catch {
    throw new ApiError(
      500,
      "signing_key_invalid",
      "SIGNING_KEY geçerli bir Ed25519 PKCS#8 anahtarı değil",
    );
  }

  // İmza üretildikten SONRA tüketilir: imza hatasında istemci aynı nonce ile
  // yeniden deneyebilir. Tüketim DO içinde atomiktir ve token durumunu aynı
  // işlemde yeniden doğrular; eşzamanlı ikinci doğrulama ya da araya giren
  // iptal/sıfırlama belge verilmesine yol açamaz.
  const consumed = await coordinator(env).consumeNonce(
    nonce,
    prepared.token_hash,
    buildId,
  );
  if (!consumed.ok) {
    switch (consumed.error) {
      case "nonce_not_found":
        throw new ApiError(
          401,
          "nonce_not_found",
          "Nonce bulunamadı, süresi dolmuş ya da daha önce kullanılmış",
        );
      case "invalid_token":
        throw new ApiError(401, "invalid_token", "Token bulunamadı");
      case "token_revoked":
        throw new ApiError(403, "token_revoked", "Token iptal edilmiş");
      case "token_expired":
        throw new ApiError(403, "token_expired", "Token süresi dolmuş");
      case "device_mismatch":
        throw new ApiError(
          403,
          "device_mismatch",
          "Cihaz bağlantısı sıfırlanmış ya da değişmiş",
        );
      case "build_mismatch":
        throw new ApiError(
          403,
          "build_mismatch",
          "Build kimliği token'a bağlı build ile eşleşmiyor",
        );
      default:
        return unexpected(consumed.error);
    }
  }

  return jsonResponse({
    document,
    signed_payload: base64UrlEncode(payload),
    signature: base64UrlEncode(documentSignature),
    alg: "Ed25519",
    expires_in: ttlSeconds,
  });
}

async function handleCreateToken(
  request: Request,
  env: Env,
): Promise<Response> {
  const body = await readJsonObject(request);
  const note = optionalString(body, "note", 500);
  const tokenBuildId = optionalString(body, "build_id", 200);
  if (tokenBuildId !== undefined && !/^[A-Za-z0-9._-]{1,200}$/.test(tokenBuildId)) {
    throw new ApiError(
      400,
      "invalid_build_id",
      "build_id yalnız harf, rakam, nokta, tire ve alt çizgi içerebilir",
    );
  }
  const ttlSeconds = optionalInteger(
    body,
    "ttl_seconds",
    1,
    MAX_ADMIN_TOKEN_TTL_SECONDS,
  );

  let expiresAt: string | undefined;
  if (body.expires_at !== undefined && body.expires_at !== null) {
    const raw = requireString(body, "expires_at", 64);
    const parsed = Date.parse(raw);
    if (!Number.isFinite(parsed)) {
      throw new ApiError(
        400,
        "invalid_expires_at",
        "expires_at geçerli bir ISO-8601 tarihi olmalı",
      );
    }
    if (ttlSeconds !== undefined) {
      throw new ApiError(
        400,
        "invalid_request",
        "expires_at ve ttl_seconds birlikte kullanılamaz",
      );
    }
    expiresAt = new Date(parsed).toISOString();
  } else if (ttlSeconds !== undefined) {
    expiresAt = new Date(Date.now() + ttlSeconds * 1000).toISOString();
  }

  const createdAt = nowIso();
  const id = randomValue("tok_", 9);
  const plainToken = randomValue("glp_", 32);
  const hash = await sha256Hex(plainToken);

  const record: TokenRecord = {
    id,
    status: "active",
    created_at: createdAt,
    ...(expiresAt ? { expires_at: expiresAt } : {}),
    ...(note !== undefined ? { note } : {}),
    ...(tokenBuildId !== undefined ? { build_id: tokenBuildId } : {}),
  };
  // Yetkili kayıt DO depolamasına yazılır; KV yalnızca yedek kopyadır.
  await coordinator(env).createToken(hash, record);

  // Açık token yalnızca bu yanıtta döner; DO'da ve KV kopyasında yalnızca
  // SHA-256 özeti bulunur.
  return jsonResponse(
    {
      id,
      token: plainToken,
      status: "active",
      created_at: createdAt,
      expires_at: expiresAt ?? null,
      note: note ?? null,
      build_id: tokenBuildId ?? null,
    },
    201,
  );
}

async function handleListTokens(env: Env): Promise<Response> {
  const now = new Date();
  // KV yalnızca kopyadır: DO'daki yetkili kayıtlar KV görünümünün üzerine
  // yazılır. KV'de kalmış eski (henüz DO'ya taşınmamış) kayıtlar da listede
  // görünmeye devam eder.
  // KV kopyasındaki bir hata yönetim listesini düşürmemeli: yetkili kayıtlar
  // DO'dan okunur, KV yalnızca eski kayıtları ve gecikmiş kopyayı ekler.
  const kvTokens = env.PILOT_ACCESS
    ? await listTokensSafely(env.PILOT_ACCESS)
    : [];
  const authoritative = await coordinator(env).snapshot();
  const merged = new Map<
    string,
    { hash: string; record: TokenRecord; last_seen_at: string | null }
  >();
  for (const { hash, record } of kvTokens) {
    merged.set(hash, { hash, record, last_seen_at: null });
  }
  for (const entry of authoritative) merged.set(entry.hash, entry);

  const items = await Promise.all(
    [...merged.values()].map(async ({ hash, record, last_seen_at }) => ({
      id: record.id,
      token_hash: hash,
      status: effectiveStatus(record, now),
      created_at: record.created_at,
      expires_at: record.expires_at ?? null,
      bound_at: record.bound_at ?? null,
      last_seen_at:
        last_seen_at ??
        (env.PILOT_ACCESS
          ? await getLastSeenSafely(env.PILOT_ACCESS, hash)
          : null) ??
        record.last_seen_at ??
        null,
      revoked_at: record.revoked_at ?? null,
      device_bound: Boolean(record.device_pubkey),
      device_fingerprint: record.device_fingerprint ?? null,
      note: record.note ?? null,
      build_id: record.build_id ?? null,
    })),
  );
  items.sort((a, b) => (a.created_at < b.created_at ? 1 : -1));
  return jsonResponse({ tokens: items });
}

async function handleRevokeToken(
  env: Env,
  rawId: string,
): Promise<Response> {
  const id = decodeId(rawId);
  const outcome = await coordinator(env).revokeToken(id);
  if (!outcome.ok) {
    throw new ApiError(404, "token_not_found", "Token bulunamadı");
  }
  return jsonResponse({
    id,
    status: "revoked",
    revoked_at: outcome.revoked_at,
    ...(outcome.already_revoked ? { already_revoked: true } : {}),
  });
}

async function handleResetDevice(env: Env, rawId: string): Promise<Response> {
  const id = decodeId(rawId);
  const outcome = await coordinator(env).resetDevice(id);
  if (!outcome.ok) {
    throw new ApiError(404, "token_not_found", "Token bulunamadı");
  }
  return jsonResponse({
    id,
    status: outcome.status,
    device_bound: false,
    reset_at: outcome.reset_at,
  });
}

function decodeId(raw: string): string {
  try {
    return decodeURIComponent(raw);
  } catch {
    throw new ApiError(400, "invalid_request", "Geçersiz token id");
  }
}

async function route(request: Request, env: Env): Promise<Response> {
  const url = new URL(request.url);
  const path =
    url.pathname.length > 1 ? url.pathname.replace(/\/+$/, "") : "/";
  const method = request.method.toUpperCase();

  if (path === "/download") {
    return handleDownload(request, env);
  }

  if (path.startsWith("/updates/")) {
    return handleUpdates(request, env, url.pathname);
  }

  if (path === "/v1/health") {
    if (method !== "GET") return methodNotAllowed("GET");
    return handleHealth(env);
  }
  if (path === "/v1/enroll") {
    if (method !== "POST") return methodNotAllowed("POST");
    return handleEnroll(request, env);
  }
  if (path === "/v1/challenge") {
    if (method !== "POST") return methodNotAllowed("POST");
    return handleChallenge(request, env);
  }
  if (path === "/v1/verify") {
    if (method !== "POST") return methodNotAllowed("POST");
    return handleVerify(request, env);
  }
  if (path === "/v1/feedback") {
    if (method !== "POST") return methodNotAllowed("POST");
    return handleFeedback(request, env);
  }

  if (path === "/admin" || path.startsWith("/admin/")) {
    requireAdmin(request, env);

    if (path === "/admin/tokens") {
      if (method === "POST") return handleCreateToken(request, env);
      if (method === "GET") return handleListTokens(env);
      return methodNotAllowed("GET, POST");
    }

    const revokeMatch = path.match(/^\/admin\/tokens\/([^/]+)\/revoke$/);
    if (revokeMatch) {
      if (method !== "POST") return methodNotAllowed("POST");
      return handleRevokeToken(env, revokeMatch[1]);
    }

    const resetMatch = path.match(/^\/admin\/tokens\/([^/]+)\/reset-device$/);
    if (resetMatch) {
      if (method !== "POST") return methodNotAllowed("POST");
      return handleResetDevice(env, resetMatch[1]);
    }

    throw new ApiError(404, "not_found", "Yönetim ucu bulunamadı");
  }

  throw new ApiError(404, "not_found", "Uç bulunamadı");
}

const worker: ExportedHandler<Env> = {
  async fetch(request: Request, env: Env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (error) {
      if (error instanceof ApiError) return errorResponse(error);
      console.error("pilot worker beklenmeyen hata", error);
      return errorResponse(
        new ApiError(500, "internal_error", "Beklenmeyen sunucu hatası"),
      );
    }
  },
};

export { PilotCoordinator } from "./coordinator";

export default worker;
