import { describe, expect, it } from "vitest";
import { base64UrlEncode } from "../src/crypto";
import {
  handleFeedback,
  RateLimiter,
  type FeedbackEnv,
} from "../src/feedback";
import { ApiError } from "../src/util";

async function makeEd25519KeyPair() {
  const pair = (await crypto.subtle.generateKey(
    { name: "Ed25519" },
    true,
    ["sign", "verify"],
  )) as CryptoKeyPair;
  const pkcs8 = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  const spki = new Uint8Array(
    await crypto.subtle.exportKey("spki", pair.publicKey),
  );
  return {
    privateKey: pair.privateKey,
    pkcs8Base64: base64UrlEncode(pkcs8),
    spkiBase64: base64UrlEncode(spki),
  };
}

async function makeAccessHeader(
  privateKey: CryptoKey,
  doc: Record<string, unknown>,
): Promise<string> {
  const payloadBytes = new TextEncoder().encode(JSON.stringify(doc));
  const sig = new Uint8Array(
    await crypto.subtle.sign({ name: "Ed25519" }, privateKey, payloadBytes),
  );
  const envelope = JSON.stringify({
    signedPayload: base64UrlEncode(payloadBytes),
    signature: base64UrlEncode(sig),
  });
  return base64UrlEncode(new TextEncoder().encode(envelope));
}

function makeRequest(
  body: unknown,
  headers: Record<string, string> = {},
): Request {
  return new Request("https://pilot.ghostlens.app/v1/feedback", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "cf-connecting-ip": "203.0.113.10",
      ...headers,
    },
    body: JSON.stringify(body),
  });
}

describe("handleFeedback", () => {
  it("creates a labeled GitHub issue and sends a Slack notification", async () => {
    const calls: Array<{ url: string; init: RequestInit }> = [];
    const mockFetch: typeof fetch = async (input, init) => {
      const url = typeof input === "string" ? input : input.toString();
      calls.push({ url, init: init ?? {} });
      if (url.includes("/repos/arifferarslan/ghostlens/issues")) {
        return new Response(
          JSON.stringify({
            number: 42,
            html_url: "https://github.com/arifferarslan/ghostlens/issues/42",
          }),
          { status: 201, headers: { "content-type": "application/json" } },
        );
      }
      if (url.startsWith("https://hooks.slack.com/")) {
        return new Response("ok", { status: 200 });
      }
      throw new Error(`unexpected fetch: ${url}`);
    };

    const env: FeedbackEnv = {
      GITHUB_TOKEN: "ghp_test_token",
      GITHUB_REPO: "arifferarslan/ghostlens",
      SLACK_WEBHOOK_URL: "https://hooks.slack.com/services/T00/B00/XXX",
    };

    const res = await handleFeedback(
      makeRequest({
        category: "bug",
        area_tags: ["shortcuts", "meeting-flow"],
        title: "Pencere odak sorunu",
        details: "Toplantıda kısayola basınca panel gelmiyor.",
        diagnostics: {
          app_version: "0.2.0 (5)",
          macos_version: "Version 15.2",
          brain_name: "Claude",
          capture_mode: "text",
        },
      }),
      env,
      { fetchImpl: mockFetch, rateLimiter: new RateLimiter(5, 60_000) },
    );

    expect(res.status).toBe(201);
    const data = (await res.json()) as Record<string, unknown>;
    expect(data).toEqual({
      ok: true,
      issue_number: 42,
      slack_notified: true,
    });

    expect(calls).toHaveLength(2);
    const ghBody = JSON.parse(String(calls[0].init.body)) as {
      title: string;
      body: string;
      labels: string[];
    };
    expect(ghBody.title).toBe("[Hata] Pencere odak sorunu");
    expect(ghBody.labels).toEqual([
      "community-feedback",
      "ai-triage-ready",
      "bug",
      "meeting-flow",
      "shortcuts",
    ]);
    expect(ghBody.body).toContain("ghostlens-feedback-v1 | category:bug");
    expect(ghBody.body).toContain("0.2.0 (5)");

    const slackBody = JSON.parse(String(calls[1].init.body)) as {
      text: string;
    };
    expect(slackBody.text).toContain("#42");
    expect(slackBody.text).toContain("Pencere odak sorunu");
  });

  it("still succeeds when Slack webhook fails", async () => {
    const mockFetch: typeof fetch = async (input) => {
      const url = typeof input === "string" ? input : input.toString();
      if (url.includes("/issues")) {
        return new Response(
          JSON.stringify({
            number: 7,
            html_url: "https://github.com/arifferarslan/ghostlens/issues/7",
          }),
          { status: 201 },
        );
      }
      return new Response("webhook error", { status: 500 });
    };

    const res = await handleFeedback(
      makeRequest({ category: "ux", title: "Koyu tema ayarı" }),
      {
        GITHUB_TOKEN: "ghp_test",
        SLACK_WEBHOOK_URL: "https://hooks.slack.com/services/T/B/X",
      },
      { fetchImpl: mockFetch, rateLimiter: new RateLimiter(5, 60_000) },
    );

    expect(res.status).toBe(201);
    const data = (await res.json()) as Record<string, unknown>;
    expect(data.issue_number).toBe(7);
    expect(data.slack_notified).toBe(false);
  });

  it("rejects invalid category and empty feedback", async () => {
    const env: FeedbackEnv = { GITHUB_TOKEN: "ghp_test" };
    await expect(
      handleFeedback(
        makeRequest({ category: "invalid-cat", title: "Test" }),
        env,
        { rateLimiter: new RateLimiter(5, 60_000) },
      ),
    ).rejects.toMatchObject({ status: 400, code: "invalid_category" });

    await expect(
      handleFeedback(
        makeRequest({ category: "bug", title: "   ", details: "" }),
        env,
        { rateLimiter: new RateLimiter(5, 60_000) },
      ),
    ).rejects.toMatchObject({ status: 400, code: "empty_feedback" });
  });

  it("enforces rate limit per client", async () => {
    const mockFetch: typeof fetch = async () =>
      new Response(JSON.stringify({ number: 1, html_url: "https://example.com/1" }), {
        status: 201,
      });
    const limiter = new RateLimiter(2, 60_000);
    const env: FeedbackEnv = { GITHUB_TOKEN: "ghp_test" };
    const now = () => 1_700_000_000_000;

    await handleFeedback(makeRequest({ category: "ux", title: "1" }), env, {
      fetchImpl: mockFetch,
      rateLimiter: limiter,
      now,
    });
    await handleFeedback(makeRequest({ category: "ux", title: "2" }), env, {
      fetchImpl: mockFetch,
      rateLimiter: limiter,
      now,
    });
    await expect(
      handleFeedback(makeRequest({ category: "ux", title: "3" }), env, {
        fetchImpl: mockFetch,
        rateLimiter: limiter,
        now,
      }),
    ).rejects.toMatchObject({ status: 429, code: "rate_limited" });
  });

  it("verifies Ed25519 X-Ghostlens-Access header when required", async () => {
    const keys = await makeEd25519KeyPair();
    const nowMs = Date.parse("2026-11-28T00:00:00.000Z");
    const env: FeedbackEnv = {
      GITHUB_TOKEN: "ghp_test",
      FEEDBACK_REQUIRE_AUTH: "true",
      FEEDBACK_SIGNING_PUBLIC_KEY: keys.spkiBase64,
    };

    // Missing header -> 401
    await expect(
      handleFeedback(makeRequest({ category: "bug", title: "Test" }), env, {
        now: () => nowMs,
        rateLimiter: new RateLimiter(5, 60_000),
      }),
    ).rejects.toBeInstanceOf(ApiError);

    // Valid signed access document -> 201
    const header = await makeAccessHeader(keys.privateKey, {
      sub: "tok_1",
      device_fingerprint: "ed25519:abc123",
      build_id: "pilot-1",
      issued_at: "2026-11-27T23:00:00.000Z",
      expires_at: "2026-11-28T23:00:00.000Z",
    });

    let capturedBody = "";
    const mockFetch: typeof fetch = async (_url, init) => {
      capturedBody = String(init?.body ?? "");
      return new Response(JSON.stringify({ number: 99, html_url: "https://example.com/99" }), {
        status: 201,
      });
    };

    const res = await handleFeedback(
      makeRequest(
        { category: "feature-request", title: "Pilot önerisi" },
        { "x-ghostlens-access": header },
      ),
      env,
      {
        fetchImpl: mockFetch,
        now: () => nowMs,
        rateLimiter: new RateLimiter(5, 60_000),
      },
    );
    expect(res.status).toBe(201);
    expect(capturedBody).toContain("source:app-verified");
    expect(capturedBody).toContain("pilot-1");
  });
});
