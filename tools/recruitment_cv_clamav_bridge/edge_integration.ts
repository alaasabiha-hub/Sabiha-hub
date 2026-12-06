import { handle } from "../../supabase/functions/recruitment-cv/handler.ts";

const [statusPath, accountsPath] = Deno.args;
if (!statusPath || !accountsPath) {
  throw new Error("Pass private local Supabase status and synthetic account files");
}
const status = JSON.parse(await Deno.readTextFile(statusPath));
const accounts = JSON.parse(await Deno.readTextFile(accountsPath));
const base = String(status.API_URL ?? "").replace(/\/$/, "");
if (new URL(base).hostname !== "127.0.0.1") {
  throw new Error("This integration drill accepts loopback Supabase only");
}
const anon = String(status.ANON_KEY ?? "");
const service = String(status.SERVICE_ROLE_KEY ?? "");
const owner = accounts.users?.owner;
if (!anon || !service || !owner?.email || !owner?.password) {
  throw new Error("Synthetic local owner account or local service configuration missing");
}
const token = Deno.env.get("RECRUITMENT_CV_SCANNER_TOKEN") ?? "";
const scannerSecret = Deno.env.get("LOCAL_SCANNER_BRIDGE_TOKEN") ?? "";
if (token.length < 32 || scannerSecret !== token) {
  throw new Error("Private scanner tokens must match and remain outside output");
}

async function api(path: string, init: RequestInit = {}, jwt = anon) {
  return await fetch(`${base}${path}`, {
    ...init,
    headers: {
      apikey: anon,
      Authorization: `Bearer ${jwt}`,
      ...(init.headers ?? {}),
    },
  });
}
let sessionResponse = await api("/auth/v1/token?grant_type=password", {
  method: "POST",
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify({ email: owner.email, password: owner.password }),
});
if (!sessionResponse.ok) {
  // Prior local credentials can expire when the isolated stack is recreated.
  // Create a fresh random owner only through this loopback stack's Auth admin API.
  const randomHex = (size: number) => Array.from(
    crypto.getRandomValues(new Uint8Array(size)),
    (v) => v.toString(16).padStart(2, "0"),
  ).join("");
  const email = `clamav-owner-${randomHex(8)}@example.invalid`;
  const password = randomHex(24);
  const created = await fetch(`${base}/auth/v1/admin/users`, {
    method: "POST",
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: "Synthetic ClamAV QA owner" },
    }),
  });
  if (!created.ok) throw new Error("Loopback Auth could not create the synthetic owner");
  const createdUser = await created.json();
  const profile = await fetch(`${base}/rest/v1/staff_profiles?on_conflict=user_id`, {
    method: "POST",
    headers: {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/json",
      Prefer: "resolution=merge-duplicates,return=minimal",
    },
    body: JSON.stringify({
      user_id: createdUser.id,
      full_name: "Synthetic ClamAV QA owner",
      role: "owner",
      is_active: true,
      permissions: {},
    }),
  });
  if (!profile.ok) throw new Error("Loopback staff profile did not accept the synthetic owner role");
  sessionResponse = await api("/auth/v1/token?grant_type=password", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }),
  });
  if (!sessionResponse.ok) throw new Error("Synthetic loopback owner could not sign in");
}
const session = await sessionResponse.json();
const ownerJwt = String(session.access_token ?? "");
const ownerId = String(session.user?.id ?? "");
if (!ownerJwt || !ownerId) throw new Error("Local owner identity was missing");
const ownerHeaders = {
  apikey: anon,
  Authorization: `Bearer ${ownerJwt}`,
  "Content-Type": "application/json",
};
const callOwnerRpc = async (name: string, args: unknown) => {
  const response = await fetch(`${base}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: ownerHeaders,
    body: JSON.stringify(args),
  });
  if (!response.ok) throw new Error(`Owner RPC ${name} was rejected`);
  return await response.json();
};
const ownerState = await callOwnerRpc("recruitment_action", {
  p_action: "owner_read",
  p_data: {},
});
const branch = String(ownerState?.branches?.[0]?.id ?? "");
if (!branch) throw new Error("No QA branch available for the hidden synthetic job");

const env = (name: string) => ({
  SUPABASE_URL: base,
  SUPABASE_ANON_KEY: anon,
  SUPABASE_SERVICE_ROLE_KEY: service,
  RECRUITMENT_CV_SCANNER_URL: "https://scanner.qa.example/v1/scan",
  RECRUITMENT_CV_SCANNER_HOST: "scanner.qa.example",
  RECRUITMENT_CV_SCANNER_TOKEN: token,
}[name]);
// Only the pinned scanner host is routed to the loopback bridge. Auth, Storage,
// RPC and all other requests use the real local Supabase HTTP services.
const integratedFetch: typeof fetch = async (input, init) => {
  const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url);
  if (url.origin === "https://scanner.qa.example") {
    if (url.pathname !== "/v1/scan") throw new Error("Unexpected scanner path");
    return await fetch("http://127.0.0.1:8787/v1/scan", init);
  }
  return await fetch(input, init);
};

function makePdf(infected: boolean) {
  const encoder = new TextEncoder();
  const attachment = encoder.encode(infected
    ? "X5O!P%@AP[4\\PZX54(P^)7CC)7}$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*"
    : "Synthetic clean QA attachment");
  const chunks = [
    encoder.encode("%PDF-1.4\n"),
    encoder.encode("1 0 obj << /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles << /Names [(qa.txt) 4 0 R] >> >> >> endobj\n"),
    encoder.encode("2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n"),
    encoder.encode("3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 300 300] /Resources <<>> >> endobj\n"),
    encoder.encode("4 0 obj << /Type /Filespec /F (qa.txt) /EF << /F 5 0 R >> >> endobj\n"),
    encoder.encode(`5 0 obj << /Type /EmbeddedFile /Length ${attachment.length} >> stream\n`),
    attachment,
    encoder.encode("\nendstream endobj\n"),
  ];
  const offsets: number[] = [];
  let length = 0;
  for (const chunk of chunks) {
    offsets.push(length);
    length += chunk.length;
  }
  const prefix = chunks.reduce((all, chunk) => new Uint8Array([...all, ...chunk]), new Uint8Array());
  const xref = `xref\n0 6\n0000000000 65535 f \n${offsets.slice(0, 6).map((offset) => `${String(offset).padStart(10, "0")} 00000 n \n`).join("")}trailer << /Size 6 /Root 1 0 R >>\nstartxref\n${prefix.length}\n%%EOF\n`;
  const trailer = encoder.encode(xref);
  return new Uint8Array([...prefix, ...trailer]);
}

const resultFor = async (infected: boolean) => {
  const requestId = crypto.randomUUID();
  const run = crypto.randomUUID().slice(0, 8);
  const jobPayload = {
    request_id: crypto.randomUUID(),
    branch_id: branch,
    title_ar: "اختبار عزل ClamAV",
    title_en: `Synthetic ClamAV QA ${run}`,
    details_ar: "سجل محلي آلي مخفي، لا يحتوي بيانات شخصية",
    details_en: "Hidden local automated fixture; no personal data",
    published: true,
  };
  const job = await callOwnerRpc("recruitment_action", {
    p_action: "save_job",
    p_data: jobPayload,
  });
  const expected = infected ? "infected" : "clean";
  try {
  const capability = Array.from(crypto.getRandomValues(new Uint8Array(32)), (v) => v.toString(16).padStart(2, "0")).join("");
  const submitted = await api("/rest/v1/rpc/recruitment_action", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      p_action: "submit",
      p_data: {
        request_id: crypto.randomUUID(),
        job_id: job.job_id,
        name: "Synthetic QA candidate",
        email: `clamav-${run}@example.invalid`,
        message: "Automated local test record only",
        cv_capability_hash: await sha(new TextEncoder().encode(capability)),
      },
    }),
  });
  if (!submitted.ok) throw new Error("Synthetic applicant creation failed");
  const applicationId = String((await submitted.json()).application_id ?? "");
  const pdf = makePdf(infected);
  const upload = await handle(new Request("http://local/functions/v1/recruitment-cv", {
    method: "POST",
    headers: {
      "Content-Type": "application/pdf",
      "x-application-id": applicationId,
      "x-upload-token": capability,
    },
    body: pdf,
  }), env, integratedFetch);
  if (upload.status !== 200) throw new Error("Actual Edge handler did not complete private Storage upload");
  const uploaded = await upload.json();
  const scan = await handle(new Request("http://local/functions/v1/recruitment-cv", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${ownerJwt}`,
    },
    body: JSON.stringify({ action: "scan", application_id: applicationId, request_id: requestId }),
  }), env, integratedFetch);
  if (scan.status !== 200) {
    const detail = await scan.text();
    throw new Error(`Actual Edge handler rejected the ClamAV result (${scan.status}): ${detail}`);
  }
  const scanBody = await scan.json();
  if (scanBody.result !== expected || scanBody.state !== `quarantined_${expected}`) {
    throw new Error(`Recorded ClamAV outcome mismatch: result=${scanBody.result}, state=${scanBody.state}, expected=${expected}`);
  }
  const readback = await callOwnerRpc("owner_recruitment_cv", { p_application: applicationId });
  if (readback.state !== `quarantined_${expected}` || readback.scan?.outcome !== expected || readback.scan?.engine !== "ClamAV") {
    throw new Error("Stored owner-visible scan receipt did not match scanner result");
  }
  if (!infected) {
    const download = await handle(new Request("http://local/functions/v1/recruitment-cv", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${ownerJwt}` },
      body: JSON.stringify({ action: "download", application_id: applicationId }),
    }), env, integratedFetch);
    if (download.status !== 200) throw new Error("Clean CV download was not authorized");
  } else {
    const download = await handle(new Request("http://local/functions/v1/recruitment-cv", {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${ownerJwt}` },
      body: JSON.stringify({ action: "download", application_id: applicationId }),
    }), env, integratedFetch);
    if (download.status !== 423) throw new Error("Infected CV was not blocked from download");
  }
  return expected;
  } finally {
    const disable = await callOwnerRpc("recruitment_action", {
      p_action: "save_job",
      p_data: { ...jobPayload, id: job.job_id, published: false, request_id: crypto.randomUUID() },
    });
    if (!disable?.job_id) throw new Error("Local synthetic job cleanup did not complete");
  }
};

async function sha(bytes: Uint8Array) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((v) => v.toString(16).padStart(2, "0")).join("");
}

console.log(`PASS local Supabase Auth + Edge handler + private Storage + ClamAV clean/infected + DB receipt and infected-download block (${await resultFor(false)}, ${await resultFor(true)})`);
