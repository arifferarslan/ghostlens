import type { EffectiveStatus, TokenRecord } from "./types";

/** Yönetim uçlarının döndürdüğü, HTTP durum kodu taşıyan hata. */
export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message?: string,
  ) {
    super(message ?? code);
    this.name = "ApiError";
  }
}

const BASE_HEADERS: Record<string, string> = {
  "cache-control": "no-store",
  "content-type": "application/json; charset=utf-8",
  "x-content-type-options": "nosniff",
};

export function jsonResponse(
  body: unknown,
  status = 200,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...BASE_HEADERS, ...extraHeaders },
  });
}

export function errorResponse(error: ApiError): Response {
  return jsonResponse(
    { error: error.code, message: error.message },
    error.status,
  );
}

export function methodNotAllowed(allow: string): Response {
  return jsonResponse(
    { error: "method_not_allowed", message: `İzin verilen yöntem: ${allow}` },
    405,
    { allow },
  );
}

/** Gövdeyi JSON nesnesi olarak okur; bozuk ya da nesne olmayan gövdeyi reddeder. */
export async function readJsonObject(
  request: Request,
): Promise<Record<string, unknown>> {
  let data: unknown;
  try {
    data = await request.json();
  } catch {
    throw new ApiError(400, "invalid_json", "Gövde geçerli bir JSON olmalı");
  }
  if (data === null || typeof data !== "object" || Array.isArray(data)) {
    throw new ApiError(400, "invalid_json", "Gövde bir JSON nesnesi olmalı");
  }
  return data as Record<string, unknown>;
}

export function requireString(
  body: Record<string, unknown>,
  field: string,
  maxLength: number,
): string {
  const value = body[field];
  if (
    typeof value !== "string" ||
    value.length === 0 ||
    value.length > maxLength
  ) {
    throw new ApiError(
      400,
      "invalid_request",
      `${field} 1-${maxLength} karakterlik bir metin olmalı`,
    );
  }
  return value;
}

export function optionalString(
  body: Record<string, unknown>,
  field: string,
  maxLength: number,
): string | undefined {
  const value = body[field];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string" || value.length > maxLength) {
    throw new ApiError(
      400,
      "invalid_request",
      `${field} en fazla ${maxLength} karakterlik bir metin olmalı`,
    );
  }
  return value;
}

export function optionalInteger(
  body: Record<string, unknown>,
  field: string,
  min: number,
  max: number,
): number | undefined {
  const value = body[field];
  if (value === undefined || value === null) return undefined;
  if (!Number.isInteger(value) || (value as number) < min || (value as number) > max) {
    throw new ApiError(
      400,
      "invalid_request",
      `${field} ${min}-${max} arasında bir tam sayı olmalı`,
    );
  }
  return value as number;
}

export function nowIso(now = new Date()): string {
  return now.toISOString();
}

/** Aynı uzunluktaki iki metni, erken çıkış yapmadan karşılaştırır. */
export function constantTimeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let diff = left.length ^ right.length;
  const length = Math.max(left.length, right.length);
  for (let i = 0; i < length; i += 1) {
    diff |= (left[i] ?? 0) ^ (right[i] ?? 0);
  }
  return diff === 0;
}

export function effectiveStatus(
  record: TokenRecord,
  now = new Date(),
): EffectiveStatus {
  if (record.status === "revoked" || record.revoked_at) return "revoked";
  if (record.expires_at) {
    const expires = Date.parse(record.expires_at);
    if (!Number.isFinite(expires) || expires <= now.getTime()) return "expired";
  }
  return "active";
}

/** Token kaydını kullanıma uygun değilse uygun ApiError'ı fırlatır. */
export function assertTokenUsable(record: TokenRecord, now = new Date()): void {
  const status = effectiveStatus(record, now);
  if (status === "revoked") {
    throw new ApiError(403, "token_revoked", "Token iptal edilmiş");
  }
  if (status === "expired") {
    throw new ApiError(403, "token_expired", "Token süresi dolmuş");
  }
}
