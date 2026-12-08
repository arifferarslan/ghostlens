#!/usr/bin/env node
/**
 * Ghostlens pilot yönetim CLI'ı.
 *
 * Ortam değişkenleri:
 *   PILOT_URL           Worker adresi (ör. https://ghostlens-pilot.example.workers.dev)
 *   PILOT_ADMIN_TOKEN   ADMIN_TOKEN secret'ının değeri (yönetim komutları için)
 *
 * Örnekler:
 *   node cli/pilot-admin.mjs health
 *   node cli/pilot-admin.mjs token create --note "Ayşe — MacBook"
 *   node cli/pilot-admin.mjs token list
 *   node cli/pilot-admin.mjs token revoke tok_abc123
 *   node cli/pilot-admin.mjs device reset tok_abc123
 */

const USAGE = `Kullanım:
  pilot-admin.mjs health
  pilot-admin.mjs token create [--note <metin>] [--build-id <kimlik>] [--ttl <saniye>] [--expires-at <ISO-8601>]
  pilot-admin.mjs token list
  pilot-admin.mjs token revoke <id>
  pilot-admin.mjs device reset <id>

Ortam:
  PILOT_URL           Worker adresi (zorunlu)
  PILOT_ADMIN_TOKEN   Yönetim token'ı (yönetim komutlarında zorunlu)`;

function usage(code = 2) {
  console.error(USAGE);
  process.exit(code);
}

function fail(message, code = 1) {
  console.error(`Hata: ${message}`);
  process.exit(code);
}

function getBaseUrl() {
  const url = (
    process.env.PILOT_URL ??
    process.env.PILOT_WORKER_URL ??
    ""
  ).replace(/\/+$/, "");
  if (!url) {
    fail("PILOT_URL tanımlı değil.", 2);
  }
  return url;
}

const adminToken = process.env.PILOT_ADMIN_TOKEN ?? "";

async function request(pathname, { method = "GET", body, admin = false } = {}) {
  const headers = { accept: "application/json" };
  if (body !== undefined) headers["content-type"] = "application/json";
  if (admin) {
    if (!adminToken) {
      fail("PILOT_ADMIN_TOKEN tanımlı değil.", 2);
    }
    headers.authorization = `Bearer ${adminToken}`;
  }

  const baseUrl = getBaseUrl();
  let response;
  try {
    response = await fetch(`${baseUrl}${pathname}`, {
      method,
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch (error) {
    fail(`Worker'a ulaşılamadı (${baseUrl}): ${error.message}`);
  }

  const text = await response.text();
  let payload = null;
  if (text) {
    try {
      payload = JSON.parse(text);
    } catch {
      payload = text;
    }
  }

  if (!response.ok) {
    const code = payload?.error ?? response.status;
    const detail = payload?.message ? `: ${payload.message}` : "";
    fail(`İstek başarısız (HTTP ${response.status} ${code})${detail}`);
  }
  return payload;
}

function parseFlags(args) {
  const flags = {};
  for (let i = 0; i < args.length; i += 1) {
    const arg = args[i];
    if (!arg.startsWith("--")) {
      fail(`Beklenmeyen argüman: ${arg}`);
    }
    const separator = arg.indexOf("=");
    if (separator !== -1) {
      flags[arg.slice(2, separator)] = arg.slice(separator + 1);
      continue;
    }
    const value = args[i + 1];
    if (value === undefined) {
      fail(`${arg} bir değer bekliyor.`);
    }
    flags[arg.slice(2)] = value;
    i += 1;
  }
  return flags;
}

function print(value) {
  console.log(JSON.stringify(value, null, 2));
}

async function tokenCreate(args) {
  const flags = parseFlags(args);
  const body = {};
  if (flags.note !== undefined) body.note = flags.note;
  if (flags["build-id"] !== undefined) body.build_id = flags["build-id"];
  if (flags.ttl !== undefined) {
    const ttl = Number(flags.ttl);
    if (!Number.isInteger(ttl) || ttl <= 0) {
      fail("--ttl pozitif bir tam sayı olmalı.");
    }
    body.ttl_seconds = ttl;
  }
  if (flags["expires-at"] !== undefined) {
    body.expires_at = flags["expires-at"];
  }

  const created = await request("/admin/tokens", {
    method: "POST",
    admin: true,
    body,
  });
  console.error(
    "Uyarı: açık token yalnızca bu yanıtta gösterilir. Hemen güvenli bir yere kaydedin.",
  );
  print(created);
}

async function requireId(args, command) {
  if (args.length !== 1) {
    fail(`${command} tam olarak bir token id'si bekliyor.`);
  }
  return encodeURIComponent(args[0]);
}

async function main() {
  const [command, subcommand, ...rest] = process.argv.slice(2);

  switch (command) {
    case "health":
      print(await request("/v1/health"));
      return;

    case "token":
      if (subcommand === "create") {
        await tokenCreate(rest);
        return;
      }
      if (subcommand === "list") {
        if (rest.length > 0) fail("token list ek argüman almaz.");
        print(await request("/admin/tokens", { admin: true }));
        return;
      }
      if (subcommand === "revoke") {
        const id = await requireId(rest, "token revoke");
        print(
          await request(`/admin/tokens/${id}/revoke`, {
            method: "POST",
            admin: true,
          }),
        );
        return;
      }
      usage();

    case "device":
      if (subcommand === "reset") {
        const id = await requireId(rest, "device reset");
        print(
          await request(`/admin/tokens/${id}/reset-device`, {
            method: "POST",
            admin: true,
          }),
        );
        return;
      }
      usage();

    case "--help":
    case "-h":
    case undefined:
      usage(command === undefined ? 2 : 0);

    default:
      fail(`Bilinmeyen komut: ${command ?? ""}`);
  }
}

main().catch((error) => {
  fail(error?.message ?? String(error));
});
