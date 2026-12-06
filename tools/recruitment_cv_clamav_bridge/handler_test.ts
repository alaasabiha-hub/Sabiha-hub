import { handleClamAvRequest } from "./handler.ts";

const token = "t".repeat(48);
const pdf = new TextEncoder().encode("%PDF-1.4\nSynthetic CV only\n%%EOF\n");
const hash = async (bytes: Uint8Array) => {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = new Uint8Array(
    await crypto.subtle.digest("SHA-256", copy.buffer),
  );
  return [...digest].map((v) => v.toString(16).padStart(2, "0")).join("");
};
const request = async (bytes = pdf, bearer = token) =>
  new Request("http://127.0.0.1:8787/v1/scan", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${bearer}`,
      "Content-Type": "application/pdf",
      "X-Content-SHA256": await hash(bytes),
    },
    body: bytes,
  });
const assert = (value: unknown, message = "assertion failed") => {
  if (!value) throw new Error(message);
};

Deno.test("bridge rejects unauthenticated or malformed uploads before scanning", async () => {
  let scans = 0;
  const runtime = {
    token,
    version: async () => "ClamAV 1.4.2/27750/Thu Nov 26 10:00:00 2026",
    scan: async () => {
      scans++;
      return { code: 0, stdout: "stdin: OK\n" };
    },
    now: () => Date.parse("2026-11-27T12:00:00Z"),
  };
  const unauthorized = await handleClamAvRequest(
    await request(pdf, "wrong"),
    runtime,
  );
  assert(unauthorized.status === 401);
  const oversized = await handleClamAvRequest(
    await request(new Uint8Array(2 * 1024 * 1024 + 1)),
    runtime,
  );
  assert(oversized.status === 413);
  const wrongMime = await handleClamAvRequest(
    new Request("http://127.0.0.1/v1/scan", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "image/png",
      },
      body: pdf,
    }),
    runtime,
  );
  assert(wrongMime.status === 415);
  assert(scans === 0);
});

Deno.test("bridge returns a clean verdict only with a matching digest and fresh ClamAV signatures", async () => {
  const response = await handleClamAvRequest(await request(), {
    token,
    version: async () => "ClamAV 1.4.2/27750/Thu Nov 26 10:00:00 2026",
    scan: async () => ({ code: 0, stdout: "stdin: OK\n" }),
    now: () => Date.parse("2026-11-27T12:00:00Z"),
  });
  const result = await response.json();
  assert(response.status === 200);
  assert(result.result === "clean");
  assert(result.sha256 === await hash(pdf));
  assert(result.engine === "ClamAV");
  assert(result.signature_version === "27750");
});

Deno.test("bridge redacts detected signature names and reports only an infected verdict", async () => {
  const response = await handleClamAvRequest(await request(), {
    token,
    version: async () => "ClamAV 1.4.2/27750/Thu Nov 26 10:00:00 2026",
    scan: async () => ({
      code: 1,
      stdout: "stdin: Synthetic-Test-Signature FOUND\n",
    }),
    now: () => Date.parse("2026-11-27T12:00:00Z"),
  });
  const body = await response.text();
  assert(response.status === 200);
  assert(body.includes('"result":"infected"'));
  assert(!body.includes("Synthetic-Test-Signature"));
});

Deno.test("bridge fails closed for stale signatures, digest mismatch and ambiguous scan output", async () => {
  let scans = 0;
  const stale = await handleClamAvRequest(await request(), {
    token,
    version: async () => "ClamAV 1.4.2/27750/Thu Nov 10 10:00:00 2026",
    scan: async () => {
      scans++;
      return { code: 0, stdout: "stdin: OK\n" };
    },
    now: () => Date.parse("2026-11-27T12:00:00Z"),
  });
  assert(stale.status === 503);
  assert(scans === 0);

  const digestMismatch = await handleClamAvRequest(
    new Request("http://127.0.0.1/v1/scan", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
        "Content-Type": "application/pdf",
        "X-Content-SHA256": "0".repeat(64),
      },
      body: pdf,
    }),
    {
      token,
      version: async () => "ClamAV 1.4.2/27750/Thu Nov 26 10:00:00 2026",
      scan: async () => {
        scans++;
        return { code: 0, stdout: "stdin: OK\n" };
      },
      now: () => Date.parse("2026-11-27T12:00:00Z"),
    },
  );
  assert(digestMismatch.status === 409);
  assert(scans === 0);

  const ambiguous = await handleClamAvRequest(await request(), {
    token,
    version: async () => "ClamAV 1.4.2/27750/Thu Nov 26 10:00:00 2026",
    scan: async () => ({ code: 2, stdout: "stdin: ERROR\n" }),
    now: () => Date.parse("2026-11-27T12:00:00Z"),
  });
  assert(ambiguous.status === 503);
});
