import { describe, expect, it } from "vitest";
import { handleDownload, handleUpdates, latestBuildNumber, resolveUpdatePath } from "../src/updates";
import type { Env } from "../src/types";

function fakeKV(files: Record<string, string>) {
  return {
    async get(key: string, options?: unknown) {
      if (!(key in files)) return null;
      return options === "text" ? files[key] : new TextEncoder().encode(files[key]).buffer;
    },
  } as unknown as KVNamespace;
}

const env = (files: Record<string, string> = {}): Env =>
  ({ PILOT_ACCESS: fakeKV(files) }) as unknown as Env;

const get = (path: string, e: Env, method = "GET") =>
  handleUpdates(new Request(`https://w.test${path}`, { method }), e, path);

describe("güncelleme yolu", () => {
  it("bilinen dosyaları KV anahtarına eşler", () => {
    expect(resolveUpdatePath("/updates/pilot-1/appcast.xml")?.key).toBe("updates:pilot-1:appcast.xml");
    expect(resolveUpdatePath("/updates/pilot-1/Ghostlens-pilot-1-2.zip")?.contentType).toBe("application/zip");
    expect(resolveUpdatePath("/updates/pilot-1/notes-2.html")?.contentType).toContain("text/html");
  });

  it("yol atlama, gizli ve bilinmeyen dosyaları reddeder", () => {
    for (const p of [
      "/updates/appcast.xml", "/updates/../appcast.xml", "/updates/pilot-1/../x/appcast.xml",
      "/updates/pilot-1/secret.txt", "/updates/pilot-1/", "/updates//appcast.xml", "/updates/dev/appcast.xml",
      "/updates/pilot-1/appcast.xml/extra", "/updates/%2e%2e/appcast.xml", "/updates/pilot 1/appcast.xml",
    ]) expect(resolveUpdatePath(p), p).toBeNull();
  });
});

describe("güncelleme sunumu", () => {
  const files = { "updates:pilot-1:appcast.xml": "<rss/>" };

  it("var olan dosyayı doğru başlıklarla verir", async () => {
    const r = await get("/updates/pilot-1/appcast.xml", env(files));
    expect(r.status).toBe(200);
    expect(await r.text()).toBe("<rss/>");
    expect(r.headers.get("cache-control")).toBe("no-cache");
    expect(r.headers.get("x-content-type-options")).toBe("nosniff");
  });

  it("HEAD gövde döndürmez", async () => {
    const r = await get("/updates/pilot-1/appcast.xml", env(files), "HEAD");
    expect(r.status).toBe(200);
    expect(await r.text()).toBe("");
  });

  it("olmayan dosya 404, yazma yöntemi 405, KV yoksa 503", async () => {
    expect((await get("/updates/pilot-2/appcast.xml", env(files))).status).toBe(404);
    expect((await get("/updates/pilot-1/appcast.xml", env(files), "PUT")).status).toBe(405);
    expect((await get("/updates/pilot-1/appcast.xml", {} as Env)).status).toBe(503);
  });
});

describe("sabit indirme adresi", () => {
  const appcast = "<sparkle:version>9</sparkle:version><sparkle:version>10</sparkle:version><sparkle:version>3</sparkle:version>";
  const withBuild = (files: Record<string, string>, id = "pilot") =>
    ({ ...env(files), DOWNLOAD_BUILD_ID: id }) as Env;
  const dl = (e: Env, method = "GET") => handleDownload(new Request("https://w.test/download", { method }), e);

  it("en büyük build numarasını sayısal seçer", () => {
    expect(latestBuildNumber(appcast)).toBe(10);
    expect(latestBuildNumber("<rss/>")).toBeNull();
  });

  it("en son pakete yönlendirir ve önbelleğe alınmaz", async () => {
    const r = await dl(withBuild({ "updates:pilot:appcast.xml": appcast }));
    expect(r.status).toBe(302);
    expect(r.headers.get("location")).toBe("/updates/pilot/Ghostlens-pilot-10.zip");
    expect(r.headers.get("cache-control")).toBe("no-store");
    expect(resolveUpdatePath(r.headers.get("location")!)).not.toBeNull();
  });

  it("yayın yoksa 404, yapılandırma yoksa 503, yazma yöntemi 405", async () => {
    expect((await dl(withBuild({}))).status).toBe(404);
    expect((await dl(withBuild({ "updates:pilot:appcast.xml": "<rss/>" }))).status).toBe(404);
    expect((await dl(withBuild({}, ""))).status).toBe(503);
    expect((await dl(withBuild({}, "../x"))).status).toBe(503);
    expect((await dl(withBuild({}), "POST")).status).toBe(405);
  });
});
