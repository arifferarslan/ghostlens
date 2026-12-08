import { createServer } from "node:http";
import { handleFeedback } from "../src/feedback";
import { ApiError, errorResponse, jsonResponse, methodNotAllowed } from "../src/util";

/**
 * Taşınabilir Node.js HTTP sunucusu.
 *
 * Cloudflare Workers yerine kendi sunucunda (VPS / Docker) yalnızca geri bildirim
 * servisini çalıştırmak istediğinde kullanılır. Aynı `handleFeedback` çekirdeğini
 * çalıştırır; Cloudflare'a hiçbir bağımlılığı yoktur.
 *
 * Kullanım:
 *   npm run build:server
 *   node --env-file=.env dist/feedback-server.mjs
 */

const PORT = Number(process.env.PORT ?? 8787);
const HOST = process.env.HOST ?? "0.0.0.0";
const MAX_BODY_BYTES = 32 * 1024;

function readRequestBody(req: import("node:http").IncomingMessage): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let total = 0;
    req.on("data", (chunk: Buffer) => {
      total += chunk.length;
      if (total > MAX_BODY_BYTES) {
        reject(new ApiError(413, "payload_too_large", "İstek gövdesi çok büyük"));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolve(Buffer.concat(chunks)));
    req.on("error", reject);
  });
}

async function handleNodeRequest(
  req: import("node:http").IncomingMessage,
): Promise<Response> {
  const url = new URL(req.url ?? "/", `http://${req.headers.host ?? "localhost"}`);
  const path = url.pathname.length > 1 ? url.pathname.replace(/\/+$/, "") : "/";
  const method = (req.method ?? "GET").toUpperCase();

  if (path === "/v1/health") {
    if (method !== "GET") return methodNotAllowed("GET");
    return jsonResponse({
      status: "ok",
      runtime: "node",
      github_configured: Boolean(process.env.GITHUB_TOKEN),
      slack_configured: Boolean(process.env.SLACK_WEBHOOK_URL),
    });
  }

  if (path === "/v1/feedback") {
    if (method !== "POST") return methodNotAllowed("POST");
    const body = await readRequestBody(req);
    const headers = new Headers();
    for (const [key, value] of Object.entries(req.headers)) {
      if (typeof value === "string") headers.set(key, value);
      else if (Array.isArray(value)) headers.set(key, value.join(", "));
    }
    if (!headers.has("x-forwarded-for") && req.socket.remoteAddress) {
      headers.set("x-forwarded-for", req.socket.remoteAddress);
    }
    const webRequest = new Request(url.toString(), {
      method,
      headers,
      body: new Uint8Array(body),
    });
    return handleFeedback(webRequest, process.env);
  }

  throw new ApiError(404, "not_found", "Uç bulunamadı");
}

const server = createServer(async (req, res) => {
  let response: Response;
  try {
    response = await handleNodeRequest(req);
  } catch (error) {
    if (error instanceof ApiError) {
      response = errorResponse(error);
    } else {
      console.error("feedback-server beklenmeyen hata", error);
      response = errorResponse(
        new ApiError(500, "internal_error", "Beklenmeyen sunucu hatası"),
      );
    }
  }

  const headers: Record<string, string> = {};
  response.headers.forEach((value, key) => {
    headers[key] = value;
  });
  res.writeHead(response.status, headers);
  const buffer = Buffer.from(await response.arrayBuffer());
  res.end(buffer);
});

server.listen(PORT, HOST, () => {
  console.log(`Ghostlens feedback sunucusu dinliyor: http://${HOST}:${PORT}`);
});
