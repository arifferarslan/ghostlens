import { DurableObject } from "cloudflare:workers";

const DMG_ASSET_PATH = "/downloads/Ghostlens.dmg";
const DMG_FILENAME = "Ghostlens.dmg";
const BOT_RE = /bot|crawl|spider|slurp|mediapartners|facebookexternalhit|twitterbot|linkedinbot|whatsapp|telegrambot|slackbot|discordbot|bingpreview|headless|lighthouse|pingdom|uptimerobot|curl|wget|python-requests/i;

function todayUTC() {
  return new Date().toISOString().slice(0, 10);
}

async function dailyVisitorHash(ip, ua, day) {
  const data = new TextEncoder().encode(`${day}|${ip}|${ua}`);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return [...new Uint8Array(digest)].slice(0, 12).map((b) => b.toString(16).padStart(2, "0")).join("");
}

function cleanRef(raw, selfHost) {
  if (!raw) return "direct";
  try {
    const u = new URL(raw);
    if (u.hostname === selfHost) return "internal";
    return u.hostname.replace(/^www\./, "").slice(0, 80);
  } catch {
    return "direct";
  }
}

function timingSafeEqual(a, b) {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function isAuthorized(request, env) {
  const token = env.STATS_TOKEN;
  if (!token) return false;
  const url = new URL(request.url);
  const q = url.searchParams.get("key") || "";
  const auth = request.headers.get("authorization") || "";
  const bearer = auth.startsWith("Bearer ") ? auth.slice(7).trim() : "";
  return timingSafeEqual(q, token) || timingSafeEqual(bearer, token);
}

export class SiteAnalytics extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS daily_stats (
        day TEXT PRIMARY KEY,
        views INTEGER NOT NULL DEFAULT 0,
        uniques INTEGER NOT NULL DEFAULT 0,
        downloads INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE IF NOT EXISTS daily_visitors (
        day TEXT NOT NULL,
        hash TEXT NOT NULL,
        PRIMARY KEY (day, hash)
      );
      CREATE TABLE IF NOT EXISTS breakdowns (
        kind TEXT NOT NULL,
        key TEXT NOT NULL,
        count INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (kind, key)
      );
    `);
  }

  recordVisit({ day, hash, page, country, ref }) {
    this.sql.exec(
      `INSERT INTO daily_stats (day, views, uniques, downloads) VALUES (?, 1, 0, 0)
       ON CONFLICT(day) DO UPDATE SET views = views + 1`,
      day
    );
    const inserted = this.sql.exec(
      `INSERT OR IGNORE INTO daily_visitors (day, hash) VALUES (?, ?)`,
      day,
      hash
    );
    if (inserted.rowsWritten > 0) {
      this.sql.exec(`UPDATE daily_stats SET uniques = uniques + 1 WHERE day = ?`, day);
      this.bump("country", country || "XX");
      if (ref && ref !== "internal") this.bump("ref", ref);
    }
    this.bump("page", page || "/");
  }

  recordDownload({ day, src, country }) {
    this.sql.exec(
      `INSERT INTO daily_stats (day, views, uniques, downloads) VALUES (?, 0, 0, 1)
       ON CONFLICT(day) DO UPDATE SET downloads = downloads + 1`,
      day
    );
    this.bump("dl_src", src || "direct");
    this.bump("dl_country", country || "XX");
  }

  bump(kind, key) {
    this.sql.exec(
      `INSERT INTO breakdowns (kind, key, count) VALUES (?, ?, 1)
       ON CONFLICT(kind, key) DO UPDATE SET count = count + 1`,
      kind,
      String(key).slice(0, 80)
    );
  }

  getSummary() {
    const totals = this.sql.exec(
      `SELECT COALESCE(SUM(views), 0) AS views,
              COALESCE(SUM(uniques), 0) AS uniques,
              COALESCE(SUM(downloads), 0) AS downloads
       FROM daily_stats`
    ).one();

    const today = todayUTC();
    const todayRow = this.sql.exec(
      `SELECT views, uniques, downloads FROM daily_stats WHERE day = ?`,
      today
    ).toArray()[0] || { views: 0, uniques: 0, downloads: 0 };

    const daily = this.sql.exec(
      `SELECT day, views, uniques, downloads FROM daily_stats ORDER BY day DESC LIMIT 30`
    ).toArray();

    const top = (kind, limit = 12) =>
      this.sql.exec(
        `SELECT key, count FROM breakdowns WHERE kind = ? ORDER BY count DESC LIMIT ?`,
        kind,
        limit
      ).toArray();

    return {
      generatedAt: new Date().toISOString(),
      totals,
      today: { day: today, ...todayRow },
      daily,
      downloadSources: top("dl_src", 10),
      pages: top("page", 10),
      countries: top("country", 12),
      referrers: top("ref", 12),
    };
  }
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function renderDashboard(data) {
  const conv = data.totals.uniques > 0
    ? ((data.totals.downloads / data.totals.uniques) * 100).toFixed(1)
    : "0.0";

  const rows = (list, emptyText) =>
    list.length
      ? list.map((r) => `<tr><td>${esc(r.key)}</td><td class="num">${r.count}</td></tr>`).join("")
      : `<tr><td colspan="2" class="mute">${emptyText}</td></tr>`;

  const dailyRows = data.daily.length
    ? data.daily.map((d) =>
        `<tr><td>${esc(d.day)}</td><td class="num">${d.uniques}</td><td class="num">${d.views}</td><td class="num cyan">${d.downloads}</td></tr>`
      ).join("")
    : `<tr><td colspan="4" class="mute">Henüz veri yok.</td></tr>`;

  return `<!doctype html>
<html lang="tr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex,nofollow">
<title>Ghostlens — İstatistikler</title>
<style>
  :root { --bg:#04061a; --card:#0d1236; --line:rgba(160,170,255,.18); --ink:#f1f2ff; --mute:#9aa2d1; --cyan:#62d6ff; --copper:#f09a67; }
  * { box-sizing:border-box; }
  body { margin:0; padding:32px 20px 64px; background:var(--bg); color:var(--ink); font:15px/1.5 -apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif; }
  .wrap { max-width:980px; margin:0 auto; }
  h1 { margin:0 0 6px; font-size:28px; letter-spacing:-.02em; }
  .sub { margin:0 0 28px; color:var(--mute); font-size:13.5px; }
  .kpis { display:grid; grid-template-columns:repeat(4,1fr); gap:14px; margin-bottom:24px; }
  .kpi { padding:20px; border-radius:16px; background:var(--card); border:1px solid var(--line); }
  .kpi small { display:block; color:var(--mute); font-size:12px; text-transform:uppercase; letter-spacing:.06em; margin-bottom:8px; }
  .kpi b { display:block; font-size:32px; letter-spacing:-.03em; }
  .kpi span { display:block; margin-top:6px; font-size:12.5px; color:var(--copper); }
  .grid { display:grid; grid-template-columns:1fr 1fr; gap:16px; margin-bottom:16px; }
  .panel { padding:20px; border-radius:16px; background:var(--card); border:1px solid var(--line); }
  .panel h2 { margin:0 0 14px; font-size:16px; }
  table { width:100%; border-collapse:collapse; font-size:14px; }
  th, td { text-align:left; padding:8px 6px; border-bottom:1px solid rgba(160,170,255,.1); }
  th { color:var(--mute); font-weight:600; font-size:12px; text-transform:uppercase; letter-spacing:.04em; }
  .num { text-align:right; font-variant-numeric:tabular-nums; font-family:ui-monospace,"SF Mono",Menlo,monospace; }
  .cyan { color:var(--cyan); font-weight:700; }
  .mute { color:var(--mute); }
  @media (max-width:760px) { .kpis, .grid { grid-template-columns:1fr 1fr; } }
  @media (max-width:520px) { .kpis, .grid { grid-template-columns:1fr; } }
</style>
</head>
<body>
<div class="wrap">
  <h1>Ghostlens İstatistikler</h1>
  <p class="sub">Çerezsiz · Sunucu taraflı takip · Güncelleme: ${esc(data.generatedAt)}</p>
  <div class="kpis">
    <div class="kpi"><small>Tekil Ziyaretçi</small><b>${data.totals.uniques}</b><span>Bugün: ${data.today.uniques}</span></div>
    <div class="kpi"><small>Toplam Görüntüleme</small><b>${data.totals.views}</b><span>Bugün: ${data.today.views}</span></div>
    <div class="kpi"><small>App İndirme</small><b class="cyan">${data.totals.downloads}</b><span>Bugün: ${data.today.downloads}</span></div>
    <div class="kpi"><small>İndirme Oranı</small><b>%${conv}</b><span>İndirme / Tekil</span></div>
  </div>
  <div class="panel" style="margin-bottom:16px">
    <h2>Son 30 Gün</h2>
    <table>
      <thead><tr><th>Tarih (UTC)</th><th class="num">Tekil</th><th class="num">Görüntüleme</th><th class="num">İndirme</th></tr></thead>
      <tbody>${dailyRows}</tbody>
    </table>
  </div>
  <div class="grid">
    <div class="panel"><h2>İndirme Kaynakları</h2><table><tbody>${rows(data.downloadSources, "Henüz indirme yok.")}</tbody></table></div>
    <div class="panel"><h2>Sayfalar</h2><table><tbody>${rows(data.pages, "Henüz sayfa yok.")}</tbody></table></div>
    <div class="panel"><h2>Ülkeler</h2><table><tbody>${rows(data.countries, "Henüz veri yok.")}</tbody></table></div>
    <div class="panel"><h2>Geliş Kaynakları (Referrer)</h2><table><tbody>${rows(data.referrers, "Henüz veri yok.")}</tbody></table></div>
  </div>
</div>
</body>
</html>`;
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    const path = url.pathname;
    const ua = request.headers.get("user-agent") || "";
    const isBot = BOT_RE.test(ua);
    const country = request.cf?.country || "XX";
    const stub = env.SITE_ANALYTICS.get(env.SITE_ANALYTICS.idFromName("global"));

    if (path === "/api/hit") {
      const cors = {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "POST, OPTIONS",
        "cache-control": "no-store",
      };
      if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
      if (request.method === "POST" && !isBot) {
        const ip = request.headers.get("cf-connecting-ip") || "0.0.0.0";
        const day = todayUTC();
        const rawPage = (url.searchParams.get("p") || "/").slice(0, 64);
        const page = rawPage === "/index.html" ? "/" : rawPage;
        const ref = cleanRef(url.searchParams.get("r") || request.headers.get("referer"), "ghostlens.fulcrax.com");
        ctx.waitUntil(
          dailyVisitorHash(ip, ua, day).then((hash) =>
            stub.recordVisit({ day, hash, page, country, ref })
          )
        );
      }
      return new Response(null, { status: 204, headers: cors });
    }

    if (path === "/install.sh") {
      const assetUrl = new URL("/install.sh", url.origin);
      const assetRes = await env.ASSETS.fetch(new Request(assetUrl.toString(), {
        method: request.method === "HEAD" ? "HEAD" : "GET",
      }));
      if (!assetRes.ok) {
        return new Response("install.sh bulunamadı.", { status: 404 });
      }
      const headers = new Headers(assetRes.headers);
      headers.set("content-type", "text/plain; charset=utf-8");
      headers.set("cache-control", "public, max-age=300");
      return new Response(assetRes.body, { status: assetRes.status, headers });
    }

    if (path === "/download") {
      const src = (url.searchParams.get("src") || "direct").replace(/[^a-zA-Z0-9_-]/g, "").slice(0, 32) || "direct";
      const isInstallScript = src === "install-sh";
      if ((!isBot || isInstallScript) && request.method === "GET") {
        ctx.waitUntil(stub.recordDownload({ day: todayUTC(), src, country }));
      }
      const assetUrl = new URL(DMG_ASSET_PATH, url.origin);
      const assetReq = new Request(assetUrl.toString(), {
        method: request.method === "HEAD" ? "HEAD" : "GET",
        headers: request.headers,
      });
      const assetRes = await env.ASSETS.fetch(assetReq);
      if (!assetRes.ok) {
        return new Response("Ghostlens.dmg şu an bulunamadı.", { status: 404 });
      }
      const headers = new Headers(assetRes.headers);
      headers.set("content-type", "application/x-apple-diskimage");
      headers.set("content-disposition", `attachment; filename="${DMG_FILENAME}"`);
      headers.set("cache-control", "public, max-age=300");
      return new Response(assetRes.body, { status: assetRes.status, headers });
    }

    if (path === "/api/stats" || path === "/stats") {
      if (!env.STATS_TOKEN) {
        return new Response("STATS_TOKEN secret tanımlı değil.", { status: 503 });
      }
      if (!isAuthorized(request, env)) {
        return new Response("Yetkisiz erişim.", { status: 401 });
      }
      const data = await stub.getSummary();
      if (path === "/api/stats") {
        return new Response(JSON.stringify(data, null, 2), {
          headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
        });
      }
      return new Response(renderDashboard(data), {
        headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
      });
    }

    const isPage = request.method === "GET" && (
      path === "/" || path === "/index.html" ||
      path === "/ayarlar" || path === "/ayarlar.html" ||
      path === "/surum-notlari" || path === "/surum-notlari.html"
    );
    if (isPage && !isBot) {
      const ip = request.headers.get("cf-connecting-ip") || "0.0.0.0";
      const day = todayUTC();
      const ref = cleanRef(request.headers.get("referer"), url.hostname);
      const page = path === "/index.html" ? "/" : path;
      ctx.waitUntil(
        dailyVisitorHash(ip, ua, day).then((hash) =>
          stub.recordVisit({ day, hash, page, country, ref })
        )
      );
    }

    const res = await env.ASSETS.fetch(request);
    if (isPage) return withAssetVersion(res, env);
    return res;
  },
};

function withAssetVersion(res, env) {
  const type = res.headers.get("content-type") || "";
  const version = env.CF_VERSION_METADATA?.id;
  if (!res.ok || !version || !type.includes("text/html")) return res;
  const tag = version.slice(0, 8);
  const stamp = (attr) => ({
    element(el) {
      const url = el.getAttribute(attr);
      if (!url || /^(https?:)?\/\//i.test(url) || url.startsWith("data:")) return;
      el.setAttribute(attr, url + (url.includes("?") ? "&" : "?") + "v=" + tag);
    },
  });
  return new HTMLRewriter()
    .on('link[rel="stylesheet"][href]', stamp("href"))
    .on("script[src]", stamp("src"))
    .transform(res);
}
