const maxSize = 2 * 1024 * 1024;

export type ScanProcessResult = {
  code: number;
  stdout: string;
};
export type ScannerRuntime = {
  token: string | undefined;
  version: () => Promise<string>;
  scan: (bytes: Uint8Array) => Promise<ScanProcessResult>;
  now?: () => number;
};

const json = (value: unknown, status = 200) =>
  new Response(JSON.stringify(value), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });

function equalSecret(a: string, b: string) {
  const left = new TextEncoder().encode(a);
  const right = new TextEncoder().encode(b);
  let diff = left.length ^ right.length;
  const max = Math.max(left.length, right.length);
  for (let i = 0; i < max; i++) diff |= (left[i] ?? 0) ^ (right[i] ?? 0);
  return diff === 0;
}

async function readPdf(req: Request) {
  const declared = req.headers.get("content-length");
  if (
    declared !== null && (!/^\d+$/.test(declared) || Number(declared) > maxSize)
  ) {
    throw new Error("size");
  }
  if (!req.body) throw new Error("body");
  const reader = req.body.getReader();
  const parts: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > maxSize) {
      await reader.cancel();
      throw new Error("size");
    }
    parts.push(value);
  }
  if (size < 16) throw new Error("pdf");
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const part of parts) {
    bytes.set(part, offset);
    offset += part.length;
  }
  const head = new TextDecoder().decode(bytes.subarray(0, 9));
  const tail = new TextDecoder().decode(
    bytes.subarray(Math.max(0, size - 1024)),
  );
  if (!/^%PDF-[12]\.[0-9][\r\n ]/.test(head) || !tail.includes("%%EOF")) {
    throw new Error("pdf");
  }
  return bytes;
}

async function digest(bytes: Uint8Array) {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const hash = new Uint8Array(
    await crypto.subtle.digest("SHA-256", copy.buffer),
  );
  return [...hash].map((value) => value.toString(16).padStart(2, "0")).join("");
}

function parseClamVersion(raw: string, now: number) {
  const match = /^ClamAV\s+([^/\s]+)\/([^/\s]+)\/(.+)$/.exec(raw.trim());
  if (!match) return null;
  const signatureAt = Date.parse(match[3].trim());
  const maxAgeMs = 7 * 24 * 60 * 60 * 1000;
  if (
    !Number.isFinite(signatureAt) || signatureAt > now + 5 * 60 * 1000 ||
    now - signatureAt > maxAgeMs
  ) {
    return null;
  }
  return {
    engineVersion: match[1].slice(0, 100),
    signatureVersion: match[2].slice(0, 100),
  };
}

export async function handleClamAvRequest(
  req: Request,
  runtime: ScannerRuntime,
) {
  if (req.method !== "POST" || new URL(req.url).pathname !== "/v1/scan") {
    return json({ error: "Not found" }, 404);
  }
  const secret = runtime.token ?? "";
  const authorization = req.headers.get("authorization") ?? "";
  if (
    secret.length < 32 || !authorization.startsWith("Bearer ") ||
    !equalSecret(authorization.slice(7), secret)
  ) {
    return json({ error: "Unauthorized" }, 401);
  }
  if (
    (req.headers.get("content-type") ?? "").split(";")[0].toLowerCase() !==
      "application/pdf"
  ) {
    return json({ error: "PDF required" }, 415);
  }
  try {
    const bytes = await readPdf(req);
    const actualHash = await digest(bytes);
    const expectedHash = req.headers.get("x-content-sha256") ?? "";
    if (!/^[0-9a-f]{64}$/.test(expectedHash) || expectedHash !== actualHash) {
      return json({ error: "Content digest mismatch" }, 409);
    }
    const version = parseClamVersion(
      await runtime.version(),
      (runtime.now ?? Date.now)(),
    );
    if (!version) {
      return json({ error: "ClamAV signatures are unavailable or stale" }, 503);
    }
    const result = await runtime.scan(bytes);
    if (result.code === 0 && /:\s*OK(?:\r?\n|$)/m.test(result.stdout)) {
      return json({
        result: "clean",
        sha256: actualHash,
        engine: "ClamAV",
        engine_version: version.engineVersion,
        signature_version: version.signatureVersion,
      });
    }
    if (result.code === 1 && /:\s*.+\s+FOUND(?:\r?\n|$)/m.test(result.stdout)) {
      return json({
        result: "infected",
        sha256: actualHash,
        engine: "ClamAV",
        engine_version: version.engineVersion,
        signature_version: version.signatureVersion,
      });
    }
    return json({ error: "ClamAV did not complete a definitive scan" }, 503);
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    return json({
      error: message === "size" ? "PDF exceeds 2 MiB" : "Scan unavailable",
    }, message === "size" ? 413 : 503);
  }
}
