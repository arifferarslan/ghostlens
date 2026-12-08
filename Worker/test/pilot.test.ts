import { execFileSync } from "node:child_process";
import { createHash, generateKeyPairSync, sign, verify } from "node:crypto";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { Miniflare } from "miniflare";
import {
  afterEach,
  beforeAll,
  beforeEach,
  describe,
  expect,
  it,
  vi,
} from "vitest";
import {
  getLastSeenSafely,
  listTokensSafely,
} from "../src/store";

const ADMIN_TOKEN = "test-admin-token";
const SRC_ENTRY = fileURLToPath(new URL("../src/index.ts", import.meta.url));
const BUNDLE_PATH = fileURLToPath(
  new URL("../.test-build/worker.js", import.meta.url),
);

const workerKeyPair = generateKeyPairSync("ed25519");
const SIGNING_KEY = workerKeyPair.privateKey
  .export({ type: "pkcs8", format: "der" })
  .toString("base64");

interface Device {
  pubkey: string;
  signNonce(nonce: string): string;
}

function makeDevice(): Device {
  const { publicKey, privateKey } = generateKeyPairSync("ed25519");
  return {
    pubkey: publicKey
      .export({ type: "spki", format: "der" })
      .toString("base64url"),
    signNonce(nonce: string): string {
      return sign(null, Buffer.from(nonce, "utf8"), privateKey).toString(
        "base64url",
      );
    },
  };
}

function sha256(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

/** SPKI DER'in son 32 byte'ı ham Ed25519 anahtarıdır (CryptoKit biçimi). */
function rawPublicKey(device: Device): string {
  return Buffer.from(device.pubkey, "base64url")
    .subarray(12)
    .toString("base64url");
}

/** README'deki KV yedek dosya adı eşlemesi (`:` → `__`). */
function backupFileName(key: string): string {
  return `${key.replaceAll(":", "__")}.json`;
}

/** README'deki kurtarma komutu: yalnızca ilk `__` ayırıcıyı `:` yapar. */
function recoverKeyFromFileName(file: string): string {
  const name = file.replace(/\.json$/, "");
  return execFileSync("sed", ["s/__/:/"], { input: `${name}\n` })
    .toString()
    .trim();
}

let mf: Miniflare;

beforeAll(async () => {
  await build({
    entryPoints: [SRC_ENTRY],
    bundle: true,
    format: "esm",
    platform: "neutral",
    target: "es2022",
    external: ["cloudflare:workers"],
    outfile: BUNDLE_PATH,
    logLevel: "silent",
  });
});

interface WorkerOptions {
  /** KV bağını hiç tanımlama; DO'nun tek başına yettiğini sınamak için. */
  kv?: boolean;
  nonceTtlSeconds?: string;
}

async function makeWorker(options: WorkerOptions = {}): Promise<Miniflare> {
  const config: Record<string, unknown> = {
    modules: true,
    scriptPath: BUNDLE_PATH,
    compatibilityDate: "2026-01-01",
    durableObjects: {
      PILOT_COORDINATOR: { className: "PilotCoordinator", useSQLite: true },
    },
    bindings: {
      ADMIN_TOKEN,
      SIGNING_KEY,
      PILOT_VERSION: "test",
      ...(options.nonceTtlSeconds !== undefined
        ? { PILOT_NONCE_TTL_SECONDS: options.nonceTtlSeconds }
        : {}),
    },
  };
  if (options.kv !== false) config.kvNamespaces = ["PILOT_ACCESS"];
  const instance = new Miniflare(config as any);
  await instance.ready;
  return instance;
}

beforeEach(async () => {
  mf = await makeWorker();
});

afterEach(async () => {
  await mf.dispose();
});

interface CallOptions {
  method?: string;
  body?: unknown;
  admin?: boolean;
  headers?: Record<string, string>;
}

interface CallResult {
  status: number;
  body: any;
  text: string;
}

async function callOn(
  server: Miniflare,
  pathname: string,
  options: CallOptions = {},
): Promise<CallResult> {
  const headers: Record<string, string> = { ...(options.headers ?? {}) };
  if (options.body !== undefined) {
    headers["content-type"] = "application/json";
  }
  if (options.admin) {
    headers.authorization = `Bearer ${ADMIN_TOKEN}`;
  }
  const response = await server.dispatchFetch(`http://pilot.test${pathname}`, {
    method:
      options.method ?? (options.body !== undefined ? "POST" : "GET"),
    headers,
    body:
      options.body !== undefined ? JSON.stringify(options.body) : undefined,
  });
  const text = await response.text();
  let body: unknown = null;
  if (text) {
    try {
      body = JSON.parse(text);
    } catch {
      body = text;
    }
  }
  return { status: response.status, body, text };
}

async function call(
  pathname: string,
  options: CallOptions = {},
): Promise<CallResult> {
  return callOn(mf, pathname, options);
}

async function createToken(
  extra: Record<string, unknown> = {},
): Promise<{ id: string; token: string; [key: string]: unknown }> {
  const result = await call("/admin/tokens", {
    method: "POST",
    admin: true,
    body: extra,
  });
  expect(result.status).toBe(201);
  return result.body;
}

async function enroll(
  token: string,
  device: Device,
): Promise<CallResult> {
  return call("/v1/enroll", {
    body: { token, device_pubkey: device.pubkey },
  });
}

async function challenge(
  token: string,
  device: Device,
): Promise<CallResult> {
  return call("/v1/challenge", {
    body: { token, device_pubkey: device.pubkey },
  });
}

async function verifyAccess(
  token: string,
  device: Device,
  extra: Record<string, unknown> = {},
): Promise<{ nonce: string; result: CallResult }> {
  const challengeResult = await challenge(token, device);
  expect(challengeResult.status).toBe(200);
  const nonce = challengeResult.body.nonce as string;
  const result = await call("/v1/verify", {
    body: { nonce, signature: device.signNonce(nonce), ...extra },
  });
  return { nonce, result };
}

async function kv(): Promise<KVNamespace> {
  return (await mf.getKVNamespace("PILOT_ACCESS")) as unknown as KVNamespace;
}

describe("pilot erişim Worker'ı", () => {
  it("sağlık ucu sürüm ve KV durumunu bildirir", async () => {
    const result = await call("/v1/health");
    expect(result.status).toBe(200);
    expect(result.body.status).toBe("ok");
    expect(result.body.version).toBe("test");
    expect(result.body.kv).toBe("ok");
    expect(result.body.admin_token_configured).toBe(true);
    expect(result.body.signing_key_configured).toBe(true);
  });

  it("yönetim uçları Bearer admin token'ı ister", async () => {
    expect((await call("/admin/tokens")).status).toBe(401);

    const wrong = await call("/admin/tokens", {
      headers: { authorization: "Bearer yanlis-token" },
    });
    expect(wrong.status).toBe(401);
    expect(wrong.body.error).toBe("unauthorized");

    const ok = await call("/admin/tokens", { admin: true });
    expect(ok.status).toBe(200);
  });

  it("token oluşturur, listeler ve açık token'ı KV'de tutmaz", async () => {
    const created = await createToken({ note: "pilot-1" });
    expect(created.id).toMatch(/^tok_/);
    expect(created.token).toMatch(/^glp_/);

    const listed = await call("/admin/tokens", { admin: true });
    expect(listed.status).toBe(200);
    expect(listed.body.tokens).toHaveLength(1);
    expect(listed.body.tokens[0].id).toBe(created.id);
    expect(listed.body.tokens[0].token_hash).toBe(sha256(created.token));
    expect(listed.body.tokens[0].note).toBe("pilot-1");
    expect(listed.text).not.toContain(created.token);

    const namespace = await kv();
    const allKeys = await namespace.list();
    const tokenKeys = allKeys.keys.filter((key) =>
      key.name.startsWith("token:"),
    );
    expect(tokenKeys).toHaveLength(1);
    expect(tokenKeys[0].name).toBe(`token:${sha256(created.token)}`);

    for (const key of allKeys.keys) {
      const value = await namespace.get(key.name);
      if (value !== null) {
        expect(value).not.toContain(created.token);
      }
    }

    const record = JSON.parse(
      (await namespace.get(tokenKeys[0].name)) as string,
    );
    expect(record).not.toHaveProperty("token");
    expect(record.id).toBe(created.id);
  });

  it("kayıt mutlu yolunda cihazı bağlar", async () => {
    const created = await createToken();
    const device = makeDevice();

    const result = await enroll(created.token, device);
    expect(result.status).toBe(200);
    expect(result.body.already_bound).toBe(false);
    expect(result.body.token_id).toBe(created.id);
    expect(result.body.device_fingerprint).toMatch(/^ed25519:[0-9a-f]{64}$/);
    expect(result.body.bound_at).toEqual(expect.any(String));

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(record.device_pubkey).toBe(device.pubkey);
    expect(record.device_fingerprint).toBe(result.body.device_fingerprint);
    expect(record.bound_at).toBe(result.body.bound_at);

    // Aynı cihazla yeniden kayıt idempotenttir.
    const again = await enroll(created.token, device);
    expect(again.status).toBe(200);
    expect(again.body.already_bound).toBe(true);
    expect(again.body.bound_at).toBe(result.body.bound_at);
  });

  it("ham 32 byte cihaz anahtarını SPKI'ye normalize eder", async () => {
    const created = await createToken();
    const device = makeDevice();
    const raw = rawPublicKey(device);

    const enrolled = await call("/v1/enroll", {
      body: { token: created.token, device_pubkey: raw },
    });
    expect(enrolled.status).toBe(200);

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(record.device_pubkey).toBe(device.pubkey);

    const challengeRaw = await call("/v1/challenge", {
      body: { token: created.token, device_pubkey: raw },
    });
    expect(challengeRaw.status).toBe(200);

    const challengeSpki = await call("/v1/challenge", {
      body: { token: created.token, device_pubkey: device.pubkey },
    });
    expect(challengeSpki.status).toBe(200);

    const nonce = challengeSpki.body.nonce as string;
    const verified = await call("/v1/verify", {
      body: { nonce, signature: device.signNonce(nonce) },
    });
    expect(verified.status).toBe(200);
  });

  it("ikinci cihazı 409 device_already_bound ile reddeder", async () => {
    const created = await createToken();
    const first = makeDevice();
    const second = makeDevice();

    expect((await enroll(created.token, first)).status).toBe(200);

    const rejected = await enroll(created.token, second);
    expect(rejected.status).toBe(409);
    expect(rejected.body.error).toBe("device_already_bound");

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(record.device_pubkey).toBe(first.pubkey);
  });

  it("yönetici cihazı sıfırlayınca yeni cihaz kabul edilir", async () => {
    const created = await createToken();
    const first = makeDevice();
    const second = makeDevice();

    const firstEnroll = await enroll(created.token, first);
    expect(firstEnroll.status).toBe(200);

    const reset = await call(
      `/admin/tokens/${created.id}/reset-device`,
      { method: "POST", admin: true },
    );
    expect(reset.status).toBe(200);
    expect(reset.body.device_bound).toBe(false);

    const namespace = await kv();
    const afterReset = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(afterReset).not.toHaveProperty("device_pubkey");
    expect(afterReset).not.toHaveProperty("bound_at");

    const accepted = await enroll(created.token, second);
    expect(accepted.status).toBe(200);
    expect(accepted.body.already_bound).toBe(false);
    expect(accepted.body.device_fingerprint).not.toBe(
      firstEnroll.body.device_fingerprint,
    );

    const stored = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(stored.device_pubkey).toBe(second.pubkey);
  });

  it("build kimliğine bağlı token başka build'e belge vermez", async () => {
    const created = await createToken({ build_id: "pilot-1" });
    expect(created.build_id).toBe("pilot-1");
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const wrong = await verifyAccess(created.token, device, {
      build_id: "pilot-2",
    });
    expect(wrong.result.status).toBe(403);
    expect(wrong.result.body.error).toBe("build_mismatch");

    const missing = await verifyAccess(created.token, device);
    expect(missing.result.status).toBe(403);
    expect(missing.result.body.error).toBe("build_mismatch");

    const right = await verifyAccess(created.token, device, {
      build_id: "pilot-1",
    });
    expect(right.result.status).toBe(200);
    expect(right.result.body.document.build_id).toBe("pilot-1");

    const list = await call("/admin/tokens", { admin: true });
    const item = list.body.tokens.find(
      (t: { id: string }) => t.id === created.id,
    );
    expect(item.build_id).toBe("pilot-1");
  });

  it("geçersiz build_id ile token oluşturmayı reddeder", async () => {
    const result = await call("/admin/tokens", {
      method: "POST",
      admin: true,
      body: { build_id: "boşluk var" },
    });
    expect(result.status).toBe(400);
    expect(result.body.error).toBe("invalid_build_id");
  });

  it("nonce'u bir kez tüketir; ikinci doğrulama reddedilir", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const { nonce, result } = await verifyAccess(created.token, device, {
      build_id: "pilot-42",
    });
    expect(result.status).toBe(200);
    expect(result.body.alg).toBe("Ed25519");
    expect(result.body.document.sub).toBe(created.id);
    expect(result.body.document.build_id).toBe("pilot-42");
    expect(result.body.document.device_fingerprint).toMatch(
      /^ed25519:[0-9a-f]{64}$/,
    );

    // Nonce Durable Object depolamasında tutulur; KV'de nonce anahtarı yoktur.
    const namespace = await kv();
    expect(await namespace.get(`nonce:${nonce}`)).toBeNull();

    const replay = await call("/v1/verify", {
      body: { nonce, signature: device.signNonce(nonce) },
    });
    expect(replay.status).toBe(401);
    expect(replay.body.error).toBe("nonce_not_found");

    // Son kullanım damgası DO'da ayrı `seen:` anahtarındadır; token kaydı
    // yeniden yazılmaz (iptal/sıfırlama yarışta ezilmesin). KV'ye artık
    // yazılmaz.
    expect(await namespace.get(`seen:${sha256(created.token)}`)).toBeNull();
    const stored = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(stored).not.toHaveProperty("last_seen_at");

    const listed = await call("/admin/tokens", { admin: true });
    expect(listed.body.tokens[0].last_seen_at).toEqual(expect.any(String));
  });

  it("imzasız ve yanlış imzalı istekleri reddeder", async () => {
    const created = await createToken();
    const device = makeDevice();
    const attacker = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const challengeResult = await challenge(created.token, device);
    expect(challengeResult.status).toBe(200);
    const nonce = challengeResult.body.nonce as string;

    const unsigned = await call("/v1/verify", { body: { nonce } });
    expect(unsigned.status).toBe(400);
    expect(unsigned.body.error).toBe("invalid_request");

    const wrongSignature = await call("/v1/verify", {
      body: { nonce, signature: attacker.signNonce(nonce) },
    });
    expect(wrongSignature.status).toBe(401);
    expect(wrongSignature.body.error).toBe("invalid_signature");

    const malformed = await call("/v1/verify", {
      body: { nonce, signature: "!!!gecersiz!!!" },
    });
    expect(malformed.status).toBe(401);
    expect(malformed.body.error).toBe("invalid_signature");

    // Yanlış imza nonce'u tüketmez; doğru imzayla hâlâ kullanılabilir.
    const valid = await call("/v1/verify", {
      body: { nonce, signature: device.signNonce(nonce) },
    });
    expect(valid.status).toBe(200);
  });

  it("erişim belgesini imzalar ve 24 saatten uzun vermez", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const { result } = await verifyAccess(created.token, device);
    expect(result.status).toBe(200);

    const issuedAt = Date.parse(result.body.document.issued_at);
    const expiresAt = Date.parse(result.body.document.expires_at);
    expect(expiresAt - issuedAt).toBeLessThanOrEqual(24 * 60 * 60 * 1000);
    expect(expiresAt - issuedAt).toBeGreaterThan(0);

    const payload = Buffer.from(result.body.signed_payload, "base64url");
    expect(JSON.parse(payload.toString("utf8"))).toEqual(result.body.document);
    expect(
      verify(
        null,
        payload,
        workerKeyPair.publicKey,
        Buffer.from(result.body.signature, "base64url"),
      ),
    ).toBe(true);

    const tooLong = await verifyAccess(created.token, device, {
      ttl_seconds: 24 * 60 * 60 + 1,
    });
    expect(tooLong.result.status).toBe(400);
    expect(tooLong.result.body.error).toBe("invalid_request");

    const short = await verifyAccess(created.token, device, {
      ttl_seconds: 60,
    });
    expect(short.result.status).toBe(200);
    expect(
      Date.parse(short.result.body.document.expires_at) -
        Date.parse(short.result.body.document.issued_at),
    ).toBe(60_000);
  });

  it("iptal edilen token diğer token'ı etkilemez", async () => {
    const tokenA = await createToken({ note: "A" });
    const tokenB = await createToken({ note: "B" });
    const deviceA = makeDevice();
    const deviceB = makeDevice();

    expect((await enroll(tokenA.token, deviceA)).status).toBe(200);
    expect((await enroll(tokenB.token, deviceB)).status).toBe(200);

    // A için nonce al, sonra iptal et: doğrulama da reddedilmeli.
    const pending = await challenge(tokenA.token, deviceA);
    expect(pending.status).toBe(200);

    const revoked = await call(`/admin/tokens/${tokenA.id}/revoke`, {
      method: "POST",
      admin: true,
    });
    expect(revoked.status).toBe(200);
    expect(revoked.body.status).toBe("revoked");

    const challengeAfterRevoke = await challenge(tokenA.token, deviceA);
    expect(challengeAfterRevoke.status).toBe(403);
    expect(challengeAfterRevoke.body.error).toBe("token_revoked");

    const verifyAfterRevoke = await call("/v1/verify", {
      body: {
        nonce: pending.body.nonce,
        signature: deviceA.signNonce(pending.body.nonce),
      },
    });
    expect(verifyAfterRevoke.status).toBe(403);
    expect(verifyAfterRevoke.body.error).toBe("token_revoked");

    const healthyB = await verifyAccess(tokenB.token, deviceB);
    expect(healthyB.result.status).toBe(200);
    expect(healthyB.result.body.document.sub).toBe(tokenB.id);

    const listed = await call("/admin/tokens", { admin: true });
    const statusById = Object.fromEntries(
      listed.body.tokens.map((item: any) => [item.id, item.status]),
    );
    expect(statusById[tokenA.id]).toBe("revoked");
    expect(statusById[tokenB.id]).toBe("active");
  });

  it("süresi geçmiş token'ı reddeder ve listede expired gösterir", async () => {
    const expired = await createToken({
      expires_at: new Date(Date.now() - 60_000).toISOString(),
    });
    const device = makeDevice();

    const enrollResult = await enroll(expired.token, device);
    expect(enrollResult.status).toBe(403);
    expect(enrollResult.body.error).toBe("token_expired");

    const challengeResult = await challenge(expired.token, device);
    expect(challengeResult.status).toBe(403);
    expect(challengeResult.body.error).toBe("token_expired");

    const listed = await call("/admin/tokens", { admin: true });
    expect(listed.body.tokens[0].status).toBe("expired");
  });

  it("challenge sonrası cihaz sıfırlanırsa doğrulamayı reddeder", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const challengeResult = await challenge(created.token, device);
    const nonce = challengeResult.body.nonce as string;

    const reset = await call(
      `/admin/tokens/${created.id}/reset-device`,
      { method: "POST", admin: true },
    );
    expect(reset.status).toBe(200);

    const verifyResult = await call("/v1/verify", {
      body: { nonce, signature: device.signNonce(nonce) },
    });
    expect(verifyResult.status).toBe(403);
    expect(verifyResult.body.error).toBe("device_mismatch");
  });

  it("bilinmeyen uçta 404, yanlış yöntemde 405 döndürür", async () => {
    expect((await call("/v1/unknown")).status).toBe(404);

    const wrongMethod = await call("/v1/enroll");
    expect(wrongMethod.status).toBe(405);
    expect(wrongMethod.body.error).toBe("method_not_allowed");
  });

  it("bağlanmamış veya farklı cihazla challenge reddedilir", async () => {
    const created = await createToken();
    const device = makeDevice();
    const other = makeDevice();

    const unbound = await challenge(created.token, device);
    expect(unbound.status).toBe(403);
    expect(unbound.body.error).toBe("device_not_enrolled");

    expect((await enroll(created.token, device)).status).toBe(200);

    const mismatch = await challenge(created.token, other);
    expect(mismatch.status).toBe(403);
    expect(mismatch.body.error).toBe("device_mismatch");
  });

  it("eşzamanlı iki cihaz kaydından yalnız birini bağlar", async () => {
    const created = await createToken();
    const first = makeDevice();
    const second = makeDevice();

    const results = await Promise.all([
      enroll(created.token, first),
      enroll(created.token, second),
    ]);
    const statuses = results.map((result) => result.status).sort();
    expect(statuses).toEqual([200, 409]);

    const rejected = results.find((result) => result.status === 409);
    expect(rejected?.body.error).toBe("device_already_bound");

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect([first.pubkey, second.pubkey]).toContain(record.device_pubkey);

    const accepted = results.find((result) => result.status === 200);
    expect(accepted?.body.device_fingerprint).toBe(record.device_fingerprint);
  });

  it("aynı nonce ile eşzamanlı doğrulamadan yalnız biri belge alır", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const challengeResult = await challenge(created.token, device);
    const nonce = challengeResult.body.nonce as string;
    const signature = device.signNonce(nonce);

    const results = await Promise.all([
      call("/v1/verify", { body: { nonce, signature } }),
      call("/v1/verify", { body: { nonce, signature } }),
    ]);
    const statuses = results
      .map((result) => result.status)
      .sort((a, b) => a - b);
    expect(statuses).toEqual([200, 401]);

    const rejected = results.find((result) => result.status === 401);
    expect(rejected?.body.error).toBe("nonce_not_found");
  });

  it("eşzamanlı iptal doğrulamayla geri alınamaz", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const challengeResult = await challenge(created.token, device);
    const nonce = challengeResult.body.nonce as string;

    const [verifyResult, revokeResult] = await Promise.all([
      call("/v1/verify", {
        body: { nonce, signature: device.signNonce(nonce) },
      }),
      call(`/admin/tokens/${created.id}/revoke`, {
        method: "POST",
        admin: true,
      }),
    ]);

    expect(revokeResult.status).toBe(200);
    expect([200, 403]).toContain(verifyResult.status);

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(record.status).toBe("revoked");
    expect(record.revoked_at).toEqual(expect.any(String));

    const listed = await call("/admin/tokens", { admin: true });
    const item = listed.body.tokens.find(
      (token: any) => token.id === created.id,
    );
    expect(item.status).toBe("revoked");
  });

  it("eşzamanlı cihaz sıfırlama doğrulamayla geri alınamaz", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const challengeResult = await challenge(created.token, device);
    const nonce = challengeResult.body.nonce as string;

    const [verifyResult, resetResult] = await Promise.all([
      call("/v1/verify", {
        body: { nonce, signature: device.signNonce(nonce) },
      }),
      call(`/admin/tokens/${created.id}/reset-device`, {
        method: "POST",
        admin: true,
      }),
    ]);

    expect(resetResult.status).toBe(200);
    expect([200, 403]).toContain(verifyResult.status);

    const namespace = await kv();
    const record = JSON.parse(
      (await namespace.get(`token:${sha256(created.token)}`)) as string,
    );
    expect(record).not.toHaveProperty("device_pubkey");
    expect(record).not.toHaveProperty("device_fingerprint");
    expect(record).not.toHaveProperty("bound_at");
  });

  it("değiştirilmiş erişim belgesini imza doğrulaması reddeder", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const { result } = await verifyAccess(created.token, device, {
      build_id: "pilot-42",
    });
    expect(result.status).toBe(200);

    const payload = Buffer.from(result.body.signed_payload, "base64url");
    const signature = Buffer.from(result.body.signature, "base64url");

    expect(
      verify(null, payload, workerKeyPair.publicKey, signature),
    ).toBe(true);

    const document = JSON.parse(payload.toString("utf8"));
    document.build_id = "saldirgan";
    const tampered = Buffer.from(JSON.stringify(document), "utf8");
    expect(
      verify(null, tampered, workerKeyPair.publicKey, signature),
    ).toBe(false);

    const brokenSignature = Buffer.from(signature);
    brokenSignature[0] ^= 0xff;
    expect(
      verify(null, payload, workerKeyPair.publicKey, brokenSignature),
    ).toBe(false);
  });

  it("KV kopyası bayatlasa da güvenlik kararları DO'daki yetkili kaydı kullanır", async () => {
    const created = await createToken();
    const device = makeDevice();
    const attacker = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const namespace = await kv();
    const key = `token:${sha256(created.token)}`;
    const current = JSON.parse((await namespace.get(key)) as string);

    // KV'deki kopyayı bağlanmamış eski hâle getir.
    const unbound = { ...current };
    delete unbound.device_pubkey;
    delete unbound.device_fingerprint;
    delete unbound.bound_at;
    await namespace.put(key, JSON.stringify(unbound));

    // Yetkili kayıt DO'da olduğu için bağ korunur: ikinci cihaz reddedilir,
    // bağlı cihaz challenge alabilir.
    expect((await enroll(created.token, attacker)).status).toBe(409);
    const pending = await challenge(created.token, device);
    expect(pending.status).toBe(200);

    // İptalden sonra KV'ye yeniden aktif kopya yazılsa da DO iptali görür;
    // bekleyen nonce belge üretemez.
    const revoked = await call(`/admin/tokens/${created.id}/revoke`, {
      method: "POST",
      admin: true,
    });
    expect(revoked.status).toBe(200);
    await namespace.put(key, JSON.stringify({ ...current, status: "active" }));

    const verifyAfterRevoke = await call("/v1/verify", {
      body: {
        nonce: pending.body.nonce,
        signature: device.signNonce(pending.body.nonce),
      },
    });
    expect(verifyAfterRevoke.status).toBe(403);
    expect(verifyAfterRevoke.body.error).toBe("token_revoked");

    // Yönetim listesi de KV kopyası yerine DO'daki durumu gösterir.
    const listed = await call("/admin/tokens", { admin: true });
    const item = listed.body.tokens.find(
      (token: any) => token.id === created.id,
    );
    expect(item.status).toBe("revoked");
  });

  it("prepare sonrası iptal, nonce tüketiminde yeniden doğrulanır", async () => {
    const created = await createToken();
    const device = makeDevice();
    expect((await enroll(created.token, device)).status).toBe(200);

    const pending = await challenge(created.token, device);
    expect(pending.status).toBe(200);
    const nonce = pending.body.nonce as string;
    const signature = device.signNonce(nonce);

    // İmza doğrulaması (prepare) tamamlandıktan SONRA iptal et; belge
    // imzalanmadan önceki bu aralıkta token durumu değişmiş oluyor.
    const namespace = await mf.getDurableObjectNamespace("PILOT_COORDINATOR");
    const stub = namespace.getByName("pilot") as any;
    const prepared = await stub.prepareVerify(nonce, signature);
    expect(prepared.ok).toBe(true);

    const revoked = await call(`/admin/tokens/${created.id}/revoke`, {
      method: "POST",
      admin: true,
    });
    expect(revoked.status).toBe(200);

    const consumed = await stub.consumeNonce(nonce, sha256(created.token));
    expect(consumed).toEqual({ ok: false, error: "token_revoked" });
  });

  it("KV bağı olmadan oluşturma, doğrulama ve iptal DO üzerinden çalışır", async () => {
    const noKv = await makeWorker({ kv: false });
    try {
      const created = await callOn(noKv, "/admin/tokens", {
        method: "POST",
        admin: true,
        body: { note: "kv-yok" },
      });
      expect(created.status).toBe(201);

      const device = makeDevice();
      const enrollResult = await callOn(noKv, "/v1/enroll", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(enrollResult.status).toBe(200);

      const pending = await callOn(noKv, "/v1/challenge", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(pending.status).toBe(200);
      const nonce = pending.body.nonce as string;

      const verified = await callOn(noKv, "/v1/verify", {
        body: { nonce, signature: device.signNonce(nonce) },
      });
      expect(verified.status).toBe(200);

      // Liste KV olmadan da DO'daki yetkili kayıtlardan üretilir.
      const listed = await callOn(noKv, "/admin/tokens", { admin: true });
      expect(listed.status).toBe(200);
      expect(listed.body.tokens).toHaveLength(1);
      expect(listed.body.tokens[0].last_seen_at).toEqual(expect.any(String));

      const revoked = await callOn(
        noKv,
        `/admin/tokens/${created.body.id}/revoke`,
        { method: "POST", admin: true },
      );
      expect(revoked.status).toBe(200);

      const afterRevoke = await callOn(noKv, "/v1/challenge", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(afterRevoke.status).toBe(403);
      expect(afterRevoke.body.error).toBe("token_revoked");
    } finally {
      await noKv.dispose();
    }
  });

  it("süresi dolan nonce reddedilir", async () => {
    const shortLived = await makeWorker({ nonceTtlSeconds: "1" });
    try {
      const created = await callOn(shortLived, "/admin/tokens", {
        method: "POST",
        admin: true,
        body: {},
      });
      expect(created.status).toBe(201);

      const device = makeDevice();
      const enrollResult = await callOn(shortLived, "/v1/enroll", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(enrollResult.status).toBe(200);

      const pending = await callOn(shortLived, "/v1/challenge", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(pending.status).toBe(200);
      expect(pending.body.expires_in).toBe(1);
      const nonce = pending.body.nonce as string;

      await new Promise((resolve) => setTimeout(resolve, 1100));

      const expired = await callOn(shortLived, "/v1/verify", {
        body: { nonce, signature: device.signNonce(nonce) },
      });
      expect(expired.status).toBe(401);
      expect(expired.body.error).toBe("nonce_not_found");
    } finally {
      await shortLived.dispose();
    }
  });

  it("terk edilen challenge nonce'u alarm temizliğiyle silinir", async () => {
    const shortLived = await makeWorker({ nonceTtlSeconds: "1" });
    try {
      const created = await callOn(shortLived, "/admin/tokens", {
        method: "POST",
        admin: true,
        body: {},
      });
      expect(created.status).toBe(201);

      const device = makeDevice();
      const enrollResult = await callOn(shortLived, "/v1/enroll", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(enrollResult.status).toBe(200);

      const pending = await callOn(shortLived, "/v1/challenge", {
        body: {
          token: created.body.token,
          device_pubkey: device.pubkey,
        },
      });
      expect(pending.status).toBe(200);
      const nonce = pending.body.nonce as string;

      const namespace =
        await shortLived.getDurableObjectNamespace("PILOT_COORDINATOR");
      const stub = namespace.getByName("pilot") as any;

      // Alarm, nonce süresi dolduğunda workerd tarafından kendiliğinden
      // çalışır; doğrulama hiç denenmemiş olsa da kayıt silinir.
      await new Promise((resolve) => setTimeout(resolve, 1500));
      expect(await stub.purgeExpiredNonces()).toBe(0);

      const prepared = await stub.prepareVerify(
        nonce,
        device.signNonce(nonce),
      );
      expect(prepared).toEqual({ ok: false, error: "nonce_not_found" });
    } finally {
      await shortLived.dispose();
    }
  });

  it("KV kopyası okunamazsa DO kayıtları listelenmeye devam eder", async () => {
    const created = await createToken({ note: "kv-hatali" });
    const errorSpy = vi.spyOn(console, "error").mockImplementation(() => {});
    try {
      const brokenKv = {
        list: async () => {
          throw new Error("KV okunamadı");
        },
        get: async () => {
          throw new Error("KV okunamadı");
        },
      } as unknown as KVNamespace;

      // Yetkili kayıtlar DO'da olduğu için kopyadaki hata boş görünüm
      // üretir; çağıran taraf listeyi yine DO'dan kurar.
      await expect(listTokensSafely(brokenKv)).resolves.toEqual([]);
      await expect(getLastSeenSafely(brokenKv, "abc")).resolves.toBeNull();
      expect(errorSpy).toHaveBeenCalledTimes(2);
    } finally {
      errorSpy.mockRestore();
    }

    const listed = await call("/admin/tokens", { admin: true });
    expect(listed.status).toBe(200);
    expect(listed.body.tokens.map((token: any) => token.id)).toContain(
      created.id,
    );
  });

  it("wrangler KV bağı PILOT_ACCESS olarak tanımlıdır ve canlı kimlik sızdırmaz", () => {
    const config = readFileSync(
      fileURLToPath(new URL("../wrangler.jsonc", import.meta.url)),
      "utf8",
    );
    expect(config).toContain('"binding": "PILOT_ACCESS"');
    expect(config).not.toContain("00000000000000000000000000000000");
  });

  it("KV kurtarma eşlemesi alt çizgili kimlikleri kayıpsız geri getirir", () => {
    // base64url kimlikler `_` içerebilir; üretim `tok_` önekiyle başladığı
    // için `tok__abc` gibi çift alt çizgi de mümkündür. Kurtarma yalnızca
    // önek ayırıcısını çözmelidir.
    const keys = [
      `token:${"ab".repeat(32)}`,
      "token-id:tok_abc123",
      "token-id:tok__abc",
      "token-id:tok_a_b_c",
      "token-id:tok_",
    ];
    for (const key of keys) {
      expect(recoverKeyFromFileName(backupFileName(key))).toBe(key);
    }
  });

  it("KV erişilemezse sağlık 503 degraded döndürür", async () => {
    const degraded = new Miniflare({
      modules: true,
      scriptPath: BUNDLE_PATH,
      compatibilityDate: "2026-01-01",
      durableObjects: {
        PILOT_COORDINATOR: { className: "PilotCoordinator", useSQLite: true },
      },
      bindings: { ADMIN_TOKEN, SIGNING_KEY, PILOT_VERSION: "test" },
    });
    try {
      const response = await degraded.dispatchFetch(
        "http://pilot.test/v1/health",
      );
      expect(response.status).toBe(503);
      const body = (await response.json()) as any;
      expect(body.status).toBe("degraded");
      expect(body.kv).toBe("error");
    } finally {
      await degraded.dispose();
    }
  });
});
