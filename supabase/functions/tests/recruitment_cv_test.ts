import { handle, sha } from "../recruitment-cv/handler.ts";
const assert = (v: unknown, message = "assertion failed") => {
  if (!v) throw Error(message);
};
const app = "11111111-1111-4111-8111-111111111111",
  token = "a".repeat(64),
  pdf = new TextEncoder().encode(
    "%PDF-1.4\nSynthetic CV fixture only\n%%EOF\n",
  );
const env = (
  key: string,
) => ({
  SUPABASE_URL: "http://kong:8000",
  SUPABASE_SERVICE_ROLE_KEY: "local-service",
  SUPABASE_ANON_KEY: "local-anon",
}[key]);
const upload = (
  bytes: Uint8Array = pdf,
  headers: Record<string, string> = {},
) =>
  new Request("http://local/recruitment-cv", {
    method: "POST",
    headers: {
      "Content-Type": "application/pdf",
      "x-application-id": app,
      "x-upload-token": token,
      ...headers,
    },
    body: new Uint8Array(bytes).buffer,
  });
Deno.test("reject MIME, magic, token and streaming size before storage", async () => {
  let calls = 0;
  const fetcher = (async () => {
    calls++;
    throw Error("unexpected storage");
  }) as typeof fetch;
  for (
    const req of [
      upload(pdf, { "Content-Type": "image/png" }),
      upload(new TextEncoder().encode("not a PDF attachment")),
      upload(pdf, { "x-upload-token": "wrong" }),
      upload(new Uint8Array(2097153)),
    ]
  ) assert((await handle(req, env, fetcher)).status >= 400);
  assert(calls === 0);
});
Deno.test("capability upload stores only private immutable PDF and finalizes unscanned", async () => {
  const hash = await sha(pdf);
  const calls: string[] = [];
  const fetcher = (async (url: RequestInfo | URL, options?: RequestInit) => {
    const u = String(url);
    calls.push(u);
    if (u.endsWith("/claim_recruitment_cv")) {
      const body = JSON.parse(String(options?.body));
      assert(
        body.p_capability_hash === await sha(new TextEncoder().encode(token)),
      );
      return Response.json({ path: `${app}/${hash}.pdf`, state: "uploading" });
    }
    if (u.includes("/storage/v1/object/")) {
      assert(
        (options?.headers as Record<string, string>)["x-upsert"] === "false",
      );
      assert(options?.body instanceof Uint8Array);
      return Response.json({ Key: "private" });
    }
    return Response.json({ state: "quarantined_unscanned" });
  }) as typeof fetch;
  const result = await handle(upload(), env, fetcher);
  assert(result.status === 200);
  assert((await result.json()).state === "quarantined_unscanned");
  assert(calls.length === 3);
  assert(calls.every((c) => !c.includes(token)));
});
Deno.test("completed upload replay does not overwrite storage", async () => {
  let calls = 0;
  const hash = await sha(pdf);
  const fetcher = (async () => {
    calls++;
    return Response.json({
      path: `${app}/${hash}.pdf`,
      state: "quarantined_unscanned",
    });
  }) as typeof fetch;
  assert((await handle(upload(), env, fetcher)).status === 200);
  assert(calls === 1);
});
Deno.test("owner signed download uses owner JWT authorization and browser-safe relative path", async () => {
  const hash = await sha(pdf);
  let calls = 0;
  const fetcher = (async (url: RequestInfo | URL, options?: RequestInit) => {
    calls++;
    if (String(url).includes("/rpc/")) {
      assert(
        (options?.headers as Record<string, string>).Authorization ===
          "Bearer owner-token",
      );
      return Response.json({
        path: `${app}/${hash}.pdf`,
        state: "quarantined_unscanned",
        sha256: hash,
        size_bytes: pdf.length,
      });
    }
    assert(JSON.parse(String(options?.body)).expiresIn === 60);
    return Response.json({
      signedURL:
        `/object/sign/recruitment-cv-quarantine/${app}/${hash}.pdf?token=test-signature`,
    });
  }) as typeof fetch;
  const r = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer owner-token",
      },
      body: JSON.stringify({ action: "download", application_id: app }),
    }),
    env,
    fetcher,
  );
  const data = await r.json();
  assert(r.status === 200);
  assert(
    data.signed_path.startsWith("/object/sign/recruitment-cv-quarantine/"),
  );
  assert(!data.signed_path.includes("kong"));
  assert(data.signed_path.includes("download=CV-unscanned.pdf"));
  assert(data.state === "quarantined_unscanned");
  assert(calls === 2);
});
Deno.test("non-owner cannot obtain storage signature", async () => {
  let calls = 0;
  const fetcher = (async () => {
    calls++;
    return Response.json({ error: "owner required" }, { status: 403 });
  }) as typeof fetch;
  const r = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer employee-token",
      },
      body: JSON.stringify({ action: "download", application_id: app }),
    }),
    env,
    fetcher,
  );
  assert(r.status === 400);
  assert(calls === 1);
});

Deno.test("owner scan sends only a verified private PDF to the pinned self-hosted scanner and records the verdict", async () => {
  const owner = "22222222-2222-4222-8222-222222222222",
    hash = await sha(pdf),
    path = `${app}/${hash}.pdf`;
  const events: string[] = [];
  const configured = (key: string) =>
    ({
      ...Object.fromEntries(
        ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_ANON_KEY"].map(
          (k) => [k, env(k)],
        ),
      ),
      RECRUITMENT_CV_SCANNER_URL: "https://scanner.example.test/v1/scan",
      RECRUITMENT_CV_SCANNER_HOST: "scanner.example.test",
      RECRUITMENT_CV_SCANNER_TOKEN: "scanner-secret-".padEnd(48, "s"),
    } as Record<string, string>)[key];
  const fetcher = (async (url: RequestInfo | URL, options?: RequestInit) => {
    const u = String(url),
      headers = options?.headers as Record<string, string> | undefined;
    events.push(u);
    if (u.endsWith("/auth/v1/user")) {
      assert(headers?.Authorization === "Bearer owner-token");
      return Response.json({ id: owner });
    }
    if (u.endsWith("/rpc/owner_recruitment_cv")) {
      assert(headers?.Authorization === "Bearer owner-token");
      return Response.json({
        state: "quarantined_unscanned",
        path,
        sha256: hash,
        size_bytes: pdf.length,
      });
    }
    if (u.endsWith(`/storage/v1/object/recruitment-cv-quarantine/${path}`)) {
      return new Response(pdf, {
        headers: { "Content-Type": "application/pdf" },
      });
    }
    if (u === "https://scanner.example.test/v1/scan") {
      assert(options?.redirect === "error");
      assert(
        headers?.Authorization ===
          `Bearer ${"scanner-secret-".padEnd(48, "s")}`,
      );
      assert(headers?.["X-Content-SHA256"] === hash);
      const scanBody = options?.body;
      if (!(scanBody instanceof Uint8Array)) {
        throw Error("expected bounded PDF bytes");
      }
      assert(scanBody.length === pdf.length);
      return Response.json({
        result: "clean",
        sha256: hash,
        engine: "ClamAV",
        engine_version: "1.4.2",
        signature_version: "27750",
      });
    }
    if (u.endsWith("/rpc/record_recruitment_cv_scan")) {
      assert(headers?.Authorization === "Bearer local-service");
      const body = JSON.parse(String(options?.body));
      assert(body.p_actor === owner);
      assert(body.p_sha256 === hash);
      assert(body.p_outcome === "clean");
      return Response.json({
        state: "quarantined_clean",
        idempotent_replay: false,
      });
    }
    throw Error(`unexpected endpoint ${u}`);
  }) as typeof fetch;
  const r = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer owner-token",
      },
      body: JSON.stringify({
        action: "scan",
        application_id: app,
        request_id: "33333333-3333-4333-8333-333333333333",
      }),
    }),
    configured,
    fetcher,
  );
  const result = await r.json();
  assert(r.status === 200);
  assert(result.state === "quarantined_clean");
  assert(result.result === "clean");
  assert(events.some((u) => u === "https://scanner.example.test/v1/scan"));
});

Deno.test("malformed scanner response fails closed without recording a clean result", async () => {
  const hash = await sha(pdf), path = `${app}/${hash}.pdf`;
  let recordCalls = 0;
  const configured = (key: string) =>
    ({
      ...Object.fromEntries(
        ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_ANON_KEY"].map(
          (k) => [k, env(k)],
        ),
      ),
      RECRUITMENT_CV_SCANNER_URL: "https://scanner.example.test/v1/scan",
      RECRUITMENT_CV_SCANNER_HOST: "scanner.example.test",
      RECRUITMENT_CV_SCANNER_TOKEN: "scanner-secret-".padEnd(48, "s"),
    } as Record<string, string>)[key];
  const fetcher = (async (url: RequestInfo | URL) => {
    const u = String(url);
    if (u.endsWith("/rpc/owner_recruitment_cv")) {
      return Response.json({
        state: "quarantined_unscanned",
        path,
        sha256: hash,
        size_bytes: pdf.length,
      });
    }
    if (u.endsWith("/auth/v1/user")) {
      return Response.json({ id: "22222222-2222-4222-8222-222222222222" });
    }
    if (u.includes("/storage/v1/object/recruitment-cv-quarantine/")) {
      return new Response(pdf);
    }
    if (u === "https://scanner.example.test/v1/scan") {
      return new Response("{not-json", { status: 200 });
    }
    if (u.endsWith("/rpc/record_recruitment_cv_scan")) recordCalls++;
    throw Error(`unexpected endpoint ${u}`);
  }) as typeof fetch;
  const response = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer owner-token",
      },
      body: JSON.stringify({
        action: "scan",
        application_id: app,
        request_id: "33333333-3333-4333-8333-333333333334",
      }),
    }),
    configured,
    fetcher,
  );
  assert(response.status === 503);
  assert(recordCalls === 0);
});

Deno.test("scanner configuration absence sends no CV bytes and leaves the attachment unscanned", async () => {
  const hash = await sha(pdf), path = `${app}/${hash}.pdf`;
  let storageReads = 0, scannerCalls = 0;
  const fetcher = (async (url: RequestInfo | URL, options?: RequestInit) => {
    const u = String(url);
    if (u.endsWith("/rpc/owner_recruitment_cv")) {
      return Response.json({
        state: "quarantined_unscanned",
        path,
        sha256: hash,
        size_bytes: pdf.length,
      });
    }
    if (u.includes("/auth/v1/user")) {
      return Response.json({ id: "22222222-2222-4222-8222-222222222222" });
    }
    if (u.includes("/storage/v1/object/")) {
      storageReads++;
      return new Response(pdf);
    }
    if (u.includes("scanner.example.test")) scannerCalls++;
    throw Error(`unexpected endpoint ${u}`);
  }) as typeof fetch;
  const r = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer owner-token",
      },
      body: JSON.stringify({
        action: "scan",
        application_id: app,
        request_id: "44444444-4444-4444-8444-444444444444",
      }),
    }),
    env,
    fetcher,
  );
  const result = await r.json();
  assert(r.status === 503);
  assert(String(result.error).includes("no file was sent"));
  assert(storageReads === 0);
  assert(scannerCalls === 0);
});

Deno.test("download is denied for a CV whose owner-recorded ClamAV verdict is infected", async () => {
  const hash = await sha(pdf), path = `${app}/${hash}.pdf`;
  let signingCalls = 0;
  const fetcher = (async (url: RequestInfo | URL) => {
    const u = String(url);
    if (u.endsWith("/rpc/owner_recruitment_cv")) {
      return Response.json({
        state: "quarantined_infected",
        path,
        sha256: hash,
        size_bytes: pdf.length,
      });
    }
    if (u.includes("/storage/v1/object/sign/")) signingCalls++;
    throw Error(`unexpected endpoint ${u}`);
  }) as typeof fetch;
  const r = await handle(
    new Request("http://local", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: "Bearer owner-token",
      },
      body: JSON.stringify({ action: "download", application_id: app }),
    }),
    env,
    fetcher,
  );
  assert(r.status === 423);
  assert(signingCalls === 0);
});
