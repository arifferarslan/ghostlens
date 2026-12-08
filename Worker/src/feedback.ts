import { decodeBase64 } from "./crypto";
import { ApiError, jsonResponse, readJsonObject } from "./util";

/**
 * Taşınabilir geri bildirim (feedback) çekirdeği.
 *
 * Cloudflare'a özgü hiçbir API (KV, Durable Object, Workers runtime) kullanmaz;
 * yalnızca standart Web API (`Request`, `Response`, `fetch`, `crypto.subtle`)
 * ile çalışır. Aynı modül hem Cloudflare Worker'da hem de kendi Node.js/Docker
 * sunucunda birebir çalışır.
 */

export interface FeedbackEnv {
  /** GitHub Fine-Grained PAT (yalnızca hedef repoda Issues: Read & Write). */
  GITHUB_TOKEN?: string;
  /** Hedef repo (`sahip/repo`). Varsayılan: `arifferarslan/ghostlens`. */
  GITHUB_REPO?: string;
  /** İsteğe bağlı Slack Incoming Webhook adresi. */
  SLACK_WEBHOOK_URL?: string;
  /**
   * Ed25519 açık anahtarı (SPKI DER veya 32 byte ham, base64/base64url).
   * Tanımlı değilse `SIGNING_KEY` (PKCS#8) içinden açık anahtar türetilir.
   */
  FEEDBACK_SIGNING_PUBLIC_KEY?: string;
  /** Worker'ın mevcut Ed25519 PKCS#8 özel anahtarı (yalnızca public key türetmek için). */
  SIGNING_KEY?: string;
  /** `"true"` ise geçerli imzalı `X-Ghostlens-Access` başlığı zorunludur. */
  FEEDBACK_REQUIRE_AUTH?: string;
  /** Test veya özel dağıtım için GitHub API tabanı (varsayılan https://api.github.com). */
  GITHUB_API_BASE?: string;
}

export const ALLOWED_CATEGORIES = [
  "feature-request",
  "ux",
  "bug",
  "ai-provider",
  "privacy-perf",
] as const;

export type FeedbackCategory = (typeof ALLOWED_CATEGORIES)[number];

export const ALLOWED_AREA_TAGS = [
  "meeting-flow",
  "standing-instruction",
  "screen-reading",
  "shortcuts",
] as const;

export type FeedbackAreaTag = (typeof ALLOWED_AREA_TAGS)[number];

const CATEGORY_META: Record<
  FeedbackCategory,
  { prefix: string; labelTr: string; emoji: string }
> = {
  "feature-request": { prefix: "[Özellik]", labelTr: "Özellik", emoji: "✨" },
  ux: { prefix: "[UX]", labelTr: "Kullanım & UX", emoji: "🎨" },
  bug: { prefix: "[Hata]", labelTr: "Hata", emoji: "🐞" },
  "ai-provider": { prefix: "[AI]", labelTr: "Yeni AI / Model", emoji: "🤖" },
  "privacy-perf": {
    prefix: "[Gizlilik/Hız]",
    labelTr: "Gizlilik & Hız",
    emoji: "🛡️",
  },
};

const DEFAULT_REPO = "arifferarslan/ghostlens";
const DEFAULT_GITHUB_API_BASE = "https://api.github.com";
const MAX_TITLE_LENGTH = 140;
const MAX_DETAILS_LENGTH = 4000;
const MAX_DIAG_FIELD_LENGTH = 120;
const CLOCK_SKEW_MS = 5 * 60 * 1000;
const MAX_ACCESS_LIFETIME_MS = 24 * 60 * 60 * 1000 + CLOCK_SKEW_MS;

const RATE_LIMIT_WINDOW_MS = 10 * 60 * 1000;
const RATE_LIMIT_MAX_REQUESTS = 5;

export interface FeedbackDiagnostics {
  app_version?: string;
  macos_version?: string;
  brain_name?: string;
  capture_mode?: string;
}

export interface FeedbackPayload {
  category: FeedbackCategory;
  area_tags: FeedbackAreaTag[];
  title: string;
  details: string;
  diagnostics?: FeedbackDiagnostics;
}

export interface VerifiedAccessInfo {
  sub: string;
  device_fingerprint: string;
  build_id?: string;
}

export interface FeedbackDeps {
  fetchImpl?: typeof fetch;
  now?: () => number;
  rateLimiter?: RateLimiter;
}

/** Basit, bellek içi kayan pencere oran sınırlayıcısı (platformdan bağımsız). */
export class RateLimiter {
  private readonly hits = new Map<string, number[]>();

  constructor(
    private readonly maxRequests = RATE_LIMIT_MAX_REQUESTS,
    private readonly windowMs = RATE_LIMIT_WINDOW_MS,
  ) {}

  allow(key: string, nowMs = Date.now()): boolean {
    const cutoff = nowMs - this.windowMs;
    const recent = (this.hits.get(key) ?? []).filter((ts) => ts > cutoff);
    if (recent.length >= this.maxRequests) {
      this.hits.set(key, recent);
      return false;
    }
    recent.push(nowMs);
    this.hits.set(key, recent);
    // Bellek büyümesini sınırlı tut.
    if (this.hits.size > 1000) {
      for (const [k, timestamps] of this.hits) {
        if (timestamps.every((ts) => ts <= cutoff)) this.hits.delete(k);
      }
    }
    return true;
  }

  reset(): void {
    this.hits.clear();
  }
}

const defaultRateLimiter = new RateLimiter();

/** 32 byte ham Ed25519 açık anahtarını SPKI DER'e saran sabit önek. */
const ED25519_SPKI_PREFIX = Uint8Array.from([
  0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
]);

async function resolveSigningPublicKey(
  env: FeedbackEnv,
): Promise<CryptoKey | null> {
  if (env.FEEDBACK_SIGNING_PUBLIC_KEY?.trim()) {
    const raw = decodeBase64(env.FEEDBACK_SIGNING_PUBLIC_KEY.trim());
    const spki =
      raw.byteLength === 32
        ? concatBytes(ED25519_SPKI_PREFIX, raw)
        : raw;
    return crypto.subtle.importKey(
      "spki",
      spki as BufferSource,
      { name: "Ed25519" },
      false,
      ["verify"],
    );
  }
  if (env.SIGNING_KEY?.trim()) {
    const pkcs8 = decodeBase64(env.SIGNING_KEY.trim());
    const privateKey = await crypto.subtle.importKey(
      "pkcs8",
      pkcs8 as BufferSource,
      { name: "Ed25519" },
      true,
      ["sign"],
    );
    const jwk = (await crypto.subtle.exportKey("jwk", privateKey)) as {
      x?: string;
    };
    if (!jwk.x) return null;
    const rawPub = decodeBase64(jwk.x);
    const spki = concatBytes(ED25519_SPKI_PREFIX, rawPub);
    return crypto.subtle.importKey(
      "spki",
      spki as BufferSource,
      { name: "Ed25519" },
      false,
      ["verify"],
    );
  }
  return null;
}

function concatBytes(a: Uint8Array, b: Uint8Array): Uint8Array {
  const out = new Uint8Array(a.byteLength + b.byteLength);
  out.set(a, 0);
  out.set(b, a.byteLength);
  return out;
}

async function verifyAccessHeader(
  headerValue: string,
  env: FeedbackEnv,
  nowMs: number,
): Promise<VerifiedAccessInfo> {
  let publicKey: CryptoKey | null;
  try {
    publicKey = await resolveSigningPublicKey(env);
  } catch {
    throw new ApiError(
      500,
      "signing_key_invalid",
      "Doğrulama açık anahtarı yapılandırılmamış",
    );
  }
  if (!publicKey) {
    throw new ApiError(
      500,
      "signing_key_not_configured",
      "Doğrulama açık anahtarı tanımlı değil",
    );
  }

  let parsed: { signedPayload?: unknown; signature?: unknown };
  try {
    const jsonBytes = decodeBase64(headerValue.trim());
    const text = new TextDecoder().decode(jsonBytes);
    parsed = JSON.parse(text) as { signedPayload?: unknown; signature?: unknown };
  } catch {
    throw new ApiError(401, "invalid_access_header", "Geçersiz erişim belgesi");
  }

  if (
    typeof parsed.signedPayload !== "string" ||
    typeof parsed.signature !== "string"
  ) {
    throw new ApiError(401, "invalid_access_header", "Eksik erişim belgesi");
  }

  let payloadBytes: Uint8Array;
  let signatureBytes: Uint8Array;
  try {
    payloadBytes = decodeBase64(parsed.signedPayload);
    signatureBytes = decodeBase64(parsed.signature);
  } catch {
    throw new ApiError(401, "invalid_access_header", "Bozuk erişim belgesi");
  }

  if (signatureBytes.byteLength !== 64) {
    throw new ApiError(401, "invalid_access_signature", "Geçersiz imza");
  }

  const valid = await crypto.subtle.verify(
    { name: "Ed25519" },
    publicKey,
    signatureBytes as BufferSource,
    payloadBytes as BufferSource,
  );
  if (!valid) {
    throw new ApiError(401, "invalid_access_signature", "Belge imzası geçersiz");
  }

  let doc: Record<string, unknown>;
  try {
    doc = JSON.parse(new TextDecoder().decode(payloadBytes)) as Record<
      string,
      unknown
    >;
  } catch {
    throw new ApiError(401, "invalid_access_header", "Belge çözümlenemedi");
  }

  const sub = typeof doc.sub === "string" ? doc.sub : "";
  const fp =
    typeof doc.device_fingerprint === "string" ? doc.device_fingerprint : "";
  const buildId = typeof doc.build_id === "string" ? doc.build_id : undefined;
  const issuedMs =
    typeof doc.issued_at === "string" ? Date.parse(doc.issued_at) : NaN;
  const expiresMs =
    typeof doc.expires_at === "string" ? Date.parse(doc.expires_at) : NaN;

  if (
    !sub ||
    !fp ||
    !Number.isFinite(issuedMs) ||
    !Number.isFinite(expiresMs) ||
    expiresMs - issuedMs > MAX_ACCESS_LIFETIME_MS ||
    issuedMs > nowMs + CLOCK_SKEW_MS
  ) {
    throw new ApiError(401, "invalid_access_header", "Belge geçersiz");
  }
  if (expiresMs <= nowMs) {
    throw new ApiError(401, "access_expired", "Erişim belgesinin süresi dolmuş");
  }

  return { sub, device_fingerprint: fp, build_id: buildId };
}

function cleanField(value: unknown, maxLength: number): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") {
    throw new ApiError(400, "invalid_request", "Geçersiz alan biçimi");
  }
  const trimmed = value.trim();
  if (trimmed.length > maxLength) {
    throw new ApiError(
      400,
      "invalid_request",
      `Alan en fazla ${maxLength} karakter olabilir`,
    );
  }
  return trimmed.length > 0 ? trimmed : undefined;
}

export function validateFeedbackPayload(
  body: Record<string, unknown>,
): FeedbackPayload {
  const category = body.category;
  if (
    typeof category !== "string" ||
    !(ALLOWED_CATEGORIES as readonly string[]).includes(category)
  ) {
    throw new ApiError(400, "invalid_category", "Geçersiz geri bildirim kategorisi");
  }

  const rawAreas = body.area_tags;
  const areaSet = new Set<FeedbackAreaTag>();
  if (rawAreas !== undefined && rawAreas !== null) {
    if (!Array.isArray(rawAreas) || rawAreas.length > ALLOWED_AREA_TAGS.length) {
      throw new ApiError(400, "invalid_area_tags", "Geçersiz alan etiketleri");
    }
    for (const item of rawAreas) {
      if (
        typeof item !== "string" ||
        !(ALLOWED_AREA_TAGS as readonly string[]).includes(item)
      ) {
        throw new ApiError(400, "invalid_area_tags", "Bilinmeyen alan etiketi");
      }
      areaSet.add(item as FeedbackAreaTag);
    }
  }

  const title = cleanField(body.title, MAX_TITLE_LENGTH) ?? "";
  const details = cleanField(body.details, MAX_DETAILS_LENGTH) ?? "";

  if (!title && !details) {
    throw new ApiError(
      400,
      "empty_feedback",
      "Başlık veya detay alanından en az biri dolu olmalı",
    );
  }

  let diagnostics: FeedbackDiagnostics | undefined;
  if (body.diagnostics !== undefined && body.diagnostics !== null) {
    if (typeof body.diagnostics !== "object" || Array.isArray(body.diagnostics)) {
      throw new ApiError(400, "invalid_diagnostics", "Geçersiz ortam bilgisi");
    }
    const d = body.diagnostics as Record<string, unknown>;
    const parsedDiag: FeedbackDiagnostics = {
      app_version: cleanField(d.app_version, MAX_DIAG_FIELD_LENGTH),
      macos_version: cleanField(d.macos_version, MAX_DIAG_FIELD_LENGTH),
      brain_name: cleanField(d.brain_name, MAX_DIAG_FIELD_LENGTH),
      capture_mode: cleanField(d.capture_mode, MAX_DIAG_FIELD_LENGTH),
    };
    if (Object.values(parsedDiag).some((v) => v !== undefined)) {
      diagnostics = parsedDiag;
    }
  }

  return {
    category: category as FeedbackCategory,
    area_tags: Array.from(areaSet).sort(),
    title,
    details,
    diagnostics,
  };
}

export function buildFeedbackLabels(payload: FeedbackPayload): string[] {
  return [
    "community-feedback",
    "ai-triage-ready",
    payload.category,
    ...payload.area_tags,
  ];
}

export function formatIssueTitle(payload: FeedbackPayload): string {
  const meta = CATEGORY_META[payload.category];
  if (!payload.title) return `${meta.prefix} Ghostlens geri bildirimi`;
  return `${meta.prefix} ${payload.title}`;
}

export function formatIssueBody(
  payload: FeedbackPayload,
  verified: VerifiedAccessInfo | null,
): string {
  const labels = buildFeedbackLabels(payload);
  const tagsLine = labels.map((l) => `\`${l}\``).join(", ");
  const sourceTag = verified ? "app-verified" : "app-direct";

  const lines: string[] = [
    `<!-- ghostlens-feedback-v1 | category:${payload.category} | source:${sourceTag} -->`,
    "### Öneri / Geri Bildirim",
    payload.details || "_(Açıklama eklenmedi)_",
    "",
    "### Etiketler",
    tagsLine,
  ];

  if (payload.diagnostics) {
    lines.push("", "### Anonim Teknik Ortam");
    if (payload.diagnostics.app_version) {
      lines.push(`- **Ghostlens:** ${payload.diagnostics.app_version}`);
    }
    if (payload.diagnostics.macos_version) {
      lines.push(`- **macOS:** ${payload.diagnostics.macos_version}`);
    }
    if (payload.diagnostics.brain_name) {
      lines.push(`- **Aktif Beyin:** ${payload.diagnostics.brain_name}`);
    }
    if (payload.diagnostics.capture_mode) {
      lines.push(`- **Algılama Modu:** ${payload.diagnostics.capture_mode}`);
    }
  }

  if (verified?.build_id) {
    lines.push(`- **Dağıtım:** \`${verified.build_id}\``);
  }

  lines.push(
    "",
    "_Ghostlens uygulamasındaki Ghostlens'e Yön Ver penceresinden doğrudan gönderildi._",
  );
  return lines.join("\n");
}

function buildSlackPayload(
  payload: FeedbackPayload,
  issueNumber: number,
  issueUrl: string,
  verified: VerifiedAccessInfo | null,
): Record<string, unknown> {
  const meta = CATEGORY_META[payload.category];
  const title = formatIssueTitle(payload);
  const preview =
    payload.details.length > 500
      ? `${payload.details.slice(0, 497)}...`
      : payload.details || "_(Açıklama eklenmedi)_";

  const metaParts: string[] = [
    `*Kategori:* ${meta.labelTr}`,
    `*Issue:* <${issueUrl}|#${issueNumber}>`,
  ];
  if (payload.area_tags.length > 0) {
    metaParts.push(
      `*Alanlar:* ${payload.area_tags.map((t) => `\`${t}\``).join(" ")}`,
    );
  }
  if (payload.diagnostics?.app_version) {
    metaParts.push(`*Sürüm:* ${payload.diagnostics.app_version}`);
  }
  if (verified?.build_id) {
    metaParts.push(`*Kanal:* \`${verified.build_id}\``);
  }

  return {
    text: `${meta.emoji} ${title} (#${issueNumber})`,
    blocks: [
      {
        type: "header",
        text: {
          type: "plain_text",
          text: `${meta.emoji} ${title}`.slice(0, 150),
          emoji: true,
        },
      },
      {
        type: "section",
        text: {
          type: "mrkdwn",
          text: preview,
        },
      },
      {
        type: "context",
        elements: [
          {
            type: "mrkdwn",
            text: metaParts.join("  •  "),
          },
        ],
      },
    ],
  };
}

function clientRateLimitKey(
  request: Request,
  verified: VerifiedAccessInfo | null,
): string {
  if (verified) return `fp:${verified.device_fingerprint}`;
  const cfIp = request.headers.get("cf-connecting-ip");
  if (cfIp) return `ip:${cfIp.trim()}`;
  const xff = request.headers.get("x-forwarded-for");
  if (xff) return `ip:${xff.split(",")[0].trim()}`;
  return "ip:unknown";
}

export async function handleFeedback(
  request: Request,
  env: FeedbackEnv,
  deps: FeedbackDeps = {},
): Promise<Response> {
  const fetchImpl = deps.fetchImpl ?? fetch;
  const nowMs = (deps.now ?? Date.now)();
  const rateLimiter = deps.rateLimiter ?? defaultRateLimiter;

  if (!env.GITHUB_TOKEN?.trim()) {
    throw new ApiError(
      503,
      "feedback_not_configured",
      "Geri bildirim servisi henüz yapılandırılmadı",
    );
  }

  const accessHeader = request.headers.get("x-ghostlens-access");
  const requireAuth = env.FEEDBACK_REQUIRE_AUTH?.toLowerCase() === "true";
  let verified: VerifiedAccessInfo | null = null;

  if (accessHeader) {
    verified = await verifyAccessHeader(accessHeader, env, nowMs);
  } else if (requireAuth) {
    throw new ApiError(
      401,
      "access_required",
      "Geri bildirim göndermek için geçerli erişim belgesi gerekli",
    );
  }

  const limitKey = clientRateLimitKey(request, verified);
  if (!rateLimiter.allow(limitKey, nowMs)) {
    throw new ApiError(
      429,
      "rate_limited",
      "Çok sık geri bildirim gönderdin. Birkaç dakika sonra tekrar dene.",
    );
  }

  const rawBody = await readJsonObject(request);
  const payload = validateFeedbackPayload(rawBody);

  const repo = (env.GITHUB_REPO?.trim() || DEFAULT_REPO).replace(/^\/+|\/+$/g, "");
  if (!/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repo)) {
    throw new ApiError(
      500,
      "invalid_repo_config",
      "GITHUB_REPO biçimi geçersiz",
    );
  }

  const apiBase = (env.GITHUB_API_BASE?.trim() || DEFAULT_GITHUB_API_BASE).replace(
    /\/+$/,
    "",
  );
  const ghResponse = await fetchImpl(`${apiBase}/repos/${repo}/issues`, {
    method: "POST",
    headers: {
      authorization: `Bearer ${env.GITHUB_TOKEN.trim()}`,
      accept: "application/vnd.github+json",
      "content-type": "application/json; charset=utf-8",
      "x-github-api-version": "2022-11-28",
      "user-agent": "ghostlens-feedback/0.1",
    },
    body: JSON.stringify({
      title: formatIssueTitle(payload),
      body: formatIssueBody(payload, verified),
      labels: buildFeedbackLabels(payload),
    }),
  });

  if (!ghResponse.ok) {
    console.error("GitHub issue oluşturulamadı", ghResponse.status);
    throw new ApiError(
      502,
      "github_error",
      "Geri bildirim şu an kaydedilemedi. Biraz sonra tekrar dene.",
    );
  }

  const created = (await ghResponse.json()) as {
    number?: number;
    html_url?: string;
  };
  const issueNumber = created.number ?? 0;
  const issueUrl = created.html_url ?? `https://github.com/${repo}/issues`;

  let slackNotified = false;
  if (env.SLACK_WEBHOOK_URL?.trim()) {
    try {
      const slackRes = await fetchImpl(env.SLACK_WEBHOOK_URL.trim(), {
        method: "POST",
        headers: { "content-type": "application/json; charset=utf-8" },
        body: JSON.stringify(
          buildSlackPayload(payload, issueNumber, issueUrl, verified),
        ),
      });
      slackNotified = slackRes.ok;
      if (!slackRes.ok) {
        console.error("Slack bildirimi başarısız", slackRes.status);
      }
    } catch (err) {
      console.error("Slack bildirim hatası", err);
    }
  }

  return jsonResponse(
    {
      ok: true,
      issue_number: issueNumber,
      slack_notified: slackNotified,
    },
    201,
  );
}
