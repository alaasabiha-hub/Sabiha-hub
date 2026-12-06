export type Env = (key: string) => string | undefined;
const maxSize = 2 * 1024 * 1024;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization,apikey,content-type,x-application-id,x-upload-token",
  "Access-Control-Allow-Methods": "POST,OPTIONS",
};
const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
export async function sha(bytes: Uint8Array) {
  return [
    ...new Uint8Array(
      await crypto.subtle.digest("SHA-256", new Uint8Array(bytes).buffer),
    ),
  ].map((v) => v.toString(16).padStart(2, "0")).join("");
}
async function bounded(req: Request) {
  const declared = req.headers.get("content-length");
  if (
    declared !== null && (!/^\d+$/.test(declared) || Number(declared) > maxSize)
  ) throw Error("size");
  if (!req.body) throw Error("body");
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > maxSize) {
      await reader.cancel();
      throw Error("size");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return bytes;
}
function scannerConfig(env: Env) {
  const endpoint = env("RECRUITMENT_CV_SCANNER_URL") ?? "";
  const expectedHost = (env("RECRUITMENT_CV_SCANNER_HOST") ?? "").toLowerCase();
  const token = env("RECRUITMENT_CV_SCANNER_TOKEN") ?? "";
  if (!endpoint || !expectedHost || token.length < 32) return null;
  try {
    const url = new URL(endpoint);
    const host = url.hostname.toLowerCase();
    const isIp = /^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.includes(":");
    if (
      url.protocol !== "https:" || url.username || url.password || url.search ||
      url.hash || url.pathname !== "/v1/scan" ||
      (url.port !== "" && url.port !== "443") || host !== expectedHost ||
      isIp || host === "localhost" ||
      host.endsWith(".local") || host.endsWith(".internal")
    ) return null;
    return { url: url.toString(), token };
  } catch {
    return null;
  }
}
async function readBoundedResponse(response: Response, limit = 4096) {
  const declared = response.headers.get("content-length");
  if (
    declared !== null && (!/^\d+$/.test(declared) || Number(declared) > limit)
  ) throw Error("response-size");
  if (!response.body) return new Uint8Array();
  const reader = response.body.getReader(), chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > limit) {
      await reader.cancel();
      throw Error("response-size");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return bytes;
}
function safeVersion(value: unknown) {
  return typeof value === "string" && value.length > 0 && value.length <= 100 &&
    !/[\u0000-\u001f\u007f]/.test(value);
}
export async function handle(
  req: Request,
  env: Env,
  fetcher: typeof fetch = fetch,
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors });
  }
  if (req.method !== "POST") return json({ error: "POST required" }, 405);
  const base = env("SUPABASE_URL") ?? "",
    service = env("SUPABASE_SERVICE_ROLE_KEY") ?? "",
    anon = env("SUPABASE_ANON_KEY") ?? "";
  if (!base || !service || !anon) {
    return json({ error: "Attachment service unavailable" }, 503);
  }
  const rpc = async (name: string, args: unknown, ownerJwt?: string) => {
    const response = await fetcher(`${base}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        apikey: ownerJwt ? anon : service,
        Authorization: ownerJwt ? `Bearer ${ownerJwt}` : `Bearer ${service}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args),
    });
    if (!response.ok) throw Error("denied");
    return await response.json();
  };
  try {
    const mime = (req.headers.get("content-type") ?? "").split(";")[0].trim()
      .toLowerCase();
    if (mime === "application/json") {
      const raw = await bounded(req);
      if (raw.length > 1000) {
        return json({ error: "Invalid download request" }, 400);
      }
      const body = JSON.parse(new TextDecoder().decode(raw));
      if (
        !["download", "scan"].includes(body.action) ||
        !uuid.test(body.application_id ?? "")
      ) return json({ error: "Invalid CV request" }, 400);
      const auth = req.headers.get("authorization") ?? "";
      if (!auth.startsWith("Bearer ") || auth.length > 8192) {
        return json({ error: "Owner authentication required" }, 401);
      }
      const object = await rpc("owner_recruitment_cv", {
        p_application: body.application_id,
      }, auth.slice(7));
      if (
        !object ||
        !["quarantined_unscanned", "quarantined_clean", "quarantined_infected"]
          .includes(object.state) ||
        !new RegExp(`^${body.application_id}/[0-9a-f]{64}\\.pdf$`, "i").test(
          object.path,
        ) ||
        !/^[0-9a-f]{64}$/.test(object.sha256 ?? "") ||
        object.path !== `${body.application_id}/${object.sha256}.pdf` ||
        !Number.isInteger(object.size_bytes) || object.size_bytes < 16 ||
        object.size_bytes > maxSize
      ) return json({ error: "Attachment unavailable" }, 404);
      if (body.action === "download") {
        if (object.state === "quarantined_infected") {
          return json(
            { error: "Malware was detected; download is blocked" },
            423,
          );
        }
        const signed = await fetcher(
          `${base}/storage/v1/object/sign/recruitment-cv-quarantine/${object.path}`,
          {
            method: "POST",
            redirect: "error",
            headers: {
              apikey: service,
              Authorization: `Bearer ${service}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({ expiresIn: 60 }),
          },
        );
        if (!signed.ok) throw Error("storage");
        const result = await signed.json();
        const url = new URL(result.signedURL, "https://storage.invalid");
        if (
          url.origin !== "https://storage.invalid" ||
          url.pathname !==
            `/object/sign/recruitment-cv-quarantine/${object.path}`
        ) throw Error("signed path");
        const clean = object.state === "quarantined_clean";
        url.searchParams.set(
          "download",
          clean ? "CV-clamav-clean.pdf" : "CV-unscanned.pdf",
        );
        return json({
          signed_path: url.pathname + url.search,
          expires_in: 60,
          state: object.state,
          warning: clean
            ? null
            : "Untrusted PDF. Not malware scanned. Download attachment only; no preview or automatic processing.",
        });
      }
      if (!uuid.test(body.request_id ?? "")) {
        return json({ error: "A scan request identity is required" }, 400);
      }
      const scanner = scannerConfig(env);
      if (!scanner) {
        return json({
          error:
            "Self-hosted ClamAV scanner is not configured; the CV remains quarantined and no file was sent",
        }, 503);
      }
      const who = await fetcher(`${base}/auth/v1/user`, {
        method: "GET",
        redirect: "error",
        headers: { apikey: anon, Authorization: `Bearer ${auth.slice(7)}` },
      });
      if (!who.ok) return json({ error: "Owner authentication required" }, 401);
      const account = await who.json();
      if (!uuid.test(account?.id ?? "")) {
        return json({ error: "Owner authentication required" }, 401);
      }
      const stored = await fetcher(
        `${base}/storage/v1/object/recruitment-cv-quarantine/${object.path}`,
        {
          method: "GET",
          redirect: "error",
          headers: { apikey: service, Authorization: `Bearer ${service}` },
        },
      );
      if (!stored.ok) throw Error("storage");
      const bytes = await readBoundedResponse(stored, maxSize);
      if (
        bytes.length !== object.size_bytes || await sha(bytes) !== object.sha256
      ) {
        return json({
          error:
            "Stored CV integrity check failed; no scan result was recorded",
        }, 409);
      }
      const head = new TextDecoder().decode(bytes.subarray(0, 9)),
        tail = new TextDecoder().decode(
          bytes.subarray(Math.max(0, bytes.length - 1024)),
        );
      if (!/^%PDF-[12]\.[0-9][\r\n ]/.test(head) || !tail.includes("%%EOF")) {
        return json({
          error: "Stored PDF validation failed; no scan result was recorded",
        }, 415);
      }
      const controller = new AbortController(),
        timeout = setTimeout(() => controller.abort(), 15000);
      let scan: Record<string, unknown>;
      try {
        const scanResponse = await fetcher(scanner.url, {
          method: "POST",
          redirect: "error",
          signal: controller.signal,
          headers: {
            Authorization: `Bearer ${scanner.token}`,
            "Content-Type": "application/pdf",
            "X-Content-SHA256": object.sha256,
          },
          body: bytes,
        });
        if (!scanResponse.ok) throw Error("scanner unavailable");
        scan = JSON.parse(
          new TextDecoder().decode(await readBoundedResponse(scanResponse)),
        );
      } catch {
        return json({
          error: "ClamAV scanner did not complete; the CV remains unscanned",
        }, 503);
      } finally {
        clearTimeout(timeout);
      }
      if (
        (scan?.result !== "clean" && scan?.result !== "infected") ||
        scan?.sha256 !== object.sha256 || scan?.engine !== "ClamAV" ||
        !safeVersion(scan?.engine_version) ||
        !safeVersion(scan?.signature_version)
      ) {
        return json({
          error:
            "Scanner result could not be verified; the CV remains unscanned",
        }, 502);
      }
      const recorded = await rpc("record_recruitment_cv_scan", {
        p_request_id: body.request_id,
        p_application: body.application_id,
        p_actor: account.id,
        p_sha256: object.sha256,
        p_outcome: scan.result,
        p_engine: "ClamAV",
        p_engine_version: scan.engine_version,
        p_signature_version: scan.signature_version,
      });
      return json({
        state: recorded.state,
        result: scan.result,
        engine: "ClamAV",
        engine_version: scan.engine_version,
        signature_version: scan.signature_version,
        idempotent_replay: recorded.idempotent_replay === true,
      });
    }
    if (mime !== "application/pdf") return json({ error: "PDF required" }, 415);
    const app = req.headers.get("x-application-id") ?? "",
      token = req.headers.get("x-upload-token") ?? "";
    if (!uuid.test(app) || !/^[0-9a-f]{64}$/.test(token)) {
      return json({ error: "Invalid upload capability" }, 403);
    }
    const bytes = await bounded(req);
    const head = new TextDecoder().decode(bytes.subarray(0, 9));
    const tail = new TextDecoder().decode(
      bytes.subarray(Math.max(0, bytes.length - 1024)),
    );
    if (
      bytes.length < 16 || !/^%PDF-[12]\.[0-9][\r\n ]/.test(head) ||
      !tail.includes("%%EOF")
    ) return json({ error: "Valid PDF header and trailer required" }, 415);
    const digest = await sha(bytes);
    const claim = await rpc("claim_recruitment_cv", {
      p_application: app,
      p_capability_hash: await sha(new TextEncoder().encode(token)),
      p_size: bytes.length,
      p_sha256: digest,
    });
    if (claim.path !== `${app}/${digest}.pdf`) throw Error("path");
    if (claim.state === "uploading") {
      const uploaded = await fetcher(
        `${base}/storage/v1/object/recruitment-cv-quarantine/${claim.path}`,
        {
          method: "POST",
          headers: {
            apikey: service,
            Authorization: `Bearer ${service}`,
            "Content-Type": "application/pdf",
            "x-upsert": "false",
          },
          body: bytes,
        },
      );
      if (!uploaded.ok && uploaded.status !== 409 && uploaded.status !== 400) {
        throw Error("storage");
      }
      await rpc("finalize_recruitment_cv", {
        p_application: app,
        p_sha256: digest,
      });
    }
    return json({
      state: claim.state === "uploading"
        ? "quarantined_unscanned"
        : claim.state,
      sha256: digest,
      size_bytes: bytes.length,
    });
  } catch (e) {
    return json({
      error: e instanceof Error && e.message === "size"
        ? "PDF exceeds 2 MiB"
        : "Attachment request rejected",
    }, 400);
  }
}
