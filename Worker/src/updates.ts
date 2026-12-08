import type { Env } from "./types";

/**
 * Sparkle güncelleme dosyalarını mevcut KV namespace'inden (`PILOT_ACCESS`) salt-okunur sunar.
 *
 * Adres: GET|HEAD /updates/<build-id>/<dosya>; KV anahtarı `updates:<build-id>:<dosya>`.
 * `scripts/release-update.sh` aynı anahtarlarla yükler (`GHOSTLENS_UPDATE_BASE=https://<worker>/updates`).
 * KV değeri en çok 25 MiB'dir; pilot paketi buna sığar. Yalnız bilinen dosya adları sunulur;
 * yol atlama, gizli dosya ve anahtar listeleme mümkün değildir. Token anahtarlarıyla (`token:`) karışmaz.
 */
const BUILD_ID = /^[A-Za-z0-9._-]{1,200}$/;
const APPCAST = "appcast.xml";
const PACKAGE = /^Ghostlens-[A-Za-z0-9._-]{1,200}-\d{1,9}\.zip$/;
const NOTES = /^notes-\d{1,9}\.html$/;

export interface UpdateTarget {
  key: string;
  contentType: string;
  cacheControl: string;
}

/** `/updates/...` yolunu doğrular; geçerli değilse null. */
export function resolveUpdatePath(pathname: string): UpdateTarget | null {
  const parts = pathname.split("/");
  // ["", "updates", buildID, file]
  if (parts.length !== 4 || parts[0] !== "" || parts[1] !== "updates") return null;
  const [, , buildID, file] = parts;
  if (!BUILD_ID.test(buildID) || buildID === "." || buildID === ".." || buildID === "dev") return null;
  const key = `updates:${buildID}:${file}`;
  if (file === APPCAST) {
    return { key, contentType: "application/rss+xml; charset=utf-8", cacheControl: "no-cache" };
  }
  if (PACKAGE.test(file)) {
    return { key, contentType: "application/zip", cacheControl: "public, max-age=31536000, immutable" };
  }
  if (NOTES.test(file)) {
    return { key, contentType: "text/html; charset=utf-8", cacheControl: "public, max-age=300" };
  }
  return null;
}

export async function handleUpdates(request: Request, env: Env, pathname: string): Promise<Response> {
  const method = request.method.toUpperCase();
  if (method !== "GET" && method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  const target = resolveUpdatePath(pathname);
  if (!target) return new Response("Not Found", { status: 404 });
  if (!env.PILOT_ACCESS) return new Response("Updates storage not configured", { status: 503 });

  const data = await env.PILOT_ACCESS.get(target.key, { type: "arrayBuffer" });
  if (!data) return new Response("Not Found", { status: 404 });

  const headers = new Headers({
    "content-type": target.contentType,
    "cache-control": target.cacheControl,
    "content-length": String(data.byteLength),
    "x-content-type-options": "nosniff",
  });
  return new Response(method === "HEAD" ? null : data, { status: 200, headers });
}

/** Appcast'teki en büyük build numarası; yayın yoksa null. */
export function latestBuildNumber(appcast: string): number | null {
  const numbers = [...appcast.matchAll(/<sparkle:version>(\d{1,9})<\/sparkle:version>/g)].map((m) => Number(m[1]));
  return numbers.length ? Math.max(...numbers) : null;
}

/**
 * Sabit indirme adresi: GET|HEAD /download, ortak pilot build'inin en son paketine yönlendirir.
 * Sürüm numarası appcast'ten okunur; böylece yeni yayında sayfa ya da bağlantı değişmez.
 */
export async function handleDownload(request: Request, env: Env): Promise<Response> {
  const method = request.method.toUpperCase();
  if (method !== "GET" && method !== "HEAD") {
    return new Response("Method Not Allowed", { status: 405, headers: { allow: "GET, HEAD" } });
  }
  const buildID = env.DOWNLOAD_BUILD_ID;
  if (!buildID || !BUILD_ID.test(buildID) || !env.PILOT_ACCESS) {
    return new Response("Download not configured", { status: 503 });
  }
  const appcast = await env.PILOT_ACCESS.get(`updates:${buildID}:appcast.xml`, "text");
  const latest = appcast ? latestBuildNumber(appcast) : null;
  if (latest === null) return new Response("Not Found", { status: 404 });
  return new Response(null, {
    status: 302,
    headers: {
      location: `/updates/${buildID}/Ghostlens-${buildID}-${latest}.zip`,
      "cache-control": "no-store",
    },
  });
}
