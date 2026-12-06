import { createClient } from 'npm:@supabase/supabase-js@2.57.4';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
};
const response = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), {
  status,
  headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
});

function runtimeKey(legacy: string, mapName: string): string {
  const raw = Deno.env.get(mapName);
  if (raw) {
    try { const keys = JSON.parse(raw); if (typeof keys.default === 'string') return keys.default; } catch { /* legacy below */ }
  }
  const value = Deno.env.get(legacy);
  if (!value) throw new Error('Supabase runtime key unavailable');
  return value;
}
function randomToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
}
async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((x) => x.toString(16).padStart(2, '0')).join('');
}
Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return response(405, { error: 'POST required.' });
  let createdAuthUser: string | null = null;
  let pairingCodeConsumed = false;
  let operationStage = 'request';
  try {
    const raw = await req.text();
    if (raw.length > 12_000) return response(413, { error: 'Request too large.' });
    const body = JSON.parse(raw);
    const action = String(body.action ?? '');
    const data = body.data && typeof body.data === 'object' ? body.data : {};
    const url = Deno.env.get('SUPABASE_URL');
    if (!url) throw new Error('Supabase runtime URL unavailable');
    const publishable = runtimeKey('SUPABASE_ANON_KEY', 'SUPABASE_PUBLISHABLE_KEYS');
    const secret = runtimeKey('SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS');
    const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
    const bearer = req.headers.get('Authorization') ?? '';
    const hasOwnerToken = bearer.startsWith('Bearer ');

    if (action === 'pair') {
      operationStage = 'validate_pairing_code';
      const code = typeof data.pairing_code === 'string' ? data.pairing_code.trim() : '';
      if (!/^[A-Za-z0-9_-]{40,50}$/.test(code)) return response(401, { error_code: 'pairing_code_invalid', error: 'Pairing code is invalid, expired, or already used.' });
      operationStage = 'consume_pairing_code';
      const { data: pairing, error: consumeError } = await admin.rpc('cashier_terminal_consume_pairing', {
        p_hash: await sha256(code),
      });
      if (consumeError || !pairing || typeof pairing.pairing_id !== 'string') {
        return response(401, { error_code: 'pairing_code_invalid', error: 'Pairing code is invalid, expired, or already used.' });
      }
      pairingCodeConsumed = true;
      const terminalId = crypto.randomUUID();
      const email = `pos-device-${terminalId}@example.com`;
      // Supabase Auth uses bcrypt for passwords and rejects values over its
      // 72-byte limit. One 256-bit URL-safe token is already high entropy.
      const password = randomToken();
      operationStage = 'create_device_auth_identity';
      const { data: created, error: createError } = await admin.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { cashier_terminal_label: pairing.device_label },
      });
      if (createError || !created.user) throw createError ?? new Error('Device Auth identity could not be created');
      createdAuthUser = created.user.id;
      operationStage = 'establish_device_session';
      const kioskClient = createClient(url, publishable, { auth: { persistSession: false, autoRefreshToken: false } });
      const { data: sessionResult, error: signInError } = await kioskClient.auth.signInWithPassword({ email, password });
      if (signInError || !sessionResult.session) throw signInError ?? new Error('Device session could not be established');
      // Establish the Auth session before persisting the terminal record. If
      // sign-in fails, the catch block can remove the temporary Auth user
      // without leaving an active terminal pointing at it.
      operationStage = 'register_terminal';
      const { data: terminal, error: registerError } = await admin.rpc('cashier_terminal_register', {
        p_pairing: pairing.pairing_id,
        p_auth_user: created.user.id,
      });
      if (registerError || !terminal || typeof terminal.terminal_id !== 'string') {
        throw registerError ?? new Error('Approved device could not be registered');
      }
      // Credentials exist only in this one-time HTTPS response. Supabase Auth
      // sessions are persisted by the kiosk client; no PIN or service key is
      // returned to the device. Do not call signOut here: even a local signout
      // revokes the newly-created server session, making the returned tokens
      // unusable before the kiosk can save them. This client is memory-only.
      const session = {
        access_token: sessionResult.session.access_token,
        refresh_token: sessionResult.session.refresh_token,
      };
      createdAuthUser = null;
      operationStage = 'complete';
      return response(200, { paired: true, terminal, session });
    }

    if (!hasOwnerToken) return response(401, { error: 'Owner sign-in required.' });
    const token = bearer.slice('Bearer '.length);
    const ownerClient = createClient(url, publishable, {
      global: { headers: { Authorization: bearer } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: userResult, error: userError } = await ownerClient.auth.getUser(token);
    if (userError || !userResult.user) return response(401, { error: 'Owner session expired. Sign in again.' });
    const ownerId = userResult.user.id;
    const { data: isOwner, error: ownerCheckError } = await ownerClient.rpc('staff_admin_owner_check');
    if (ownerCheckError || isOwner !== true) return response(403, { error: 'Active owner authorization required.' });

    if (action === 'issue_pairing') {
      const branch = typeof data.branch_id === 'string' ? data.branch_id : '';
      const label = typeof data.device_label === 'string' ? data.device_label.trim() : '';
      if (!/^[0-9a-f-]{36}$/i.test(branch) || label.length < 2 || label.length > 80) {
        return response(400, { error: 'Choose an active branch and a device name.' });
      }
      const code = randomToken();
      const { data: issued, error: issueError } = await admin.rpc('cashier_terminal_issue_pairing', {
        p_owner: ownerId, p_branch: branch, p_label: label, p_hash: await sha256(code),
      });
      if (issueError || !issued) throw issueError ?? new Error('Pairing could not be issued');
      return response(200, { pairing_code: code, pairing: issued });
    }

    if (action === 'list') {
      const { data: terminals, error: listError } = await admin.rpc('cashier_terminal_list', { p_owner: ownerId });
      if (listError) throw listError;
      return response(200, { terminals: terminals ?? [] });
    }

    if (action === 'set_idle_timeout') {
      const terminalId = typeof data.terminal_id === 'string' ? data.terminal_id : '';
      const idleTimeout = data.idle_timeout_seconds;
      if (!/^[0-9a-f-]{36}$/i.test(terminalId)) {
        return response(400, { error: 'Choose a registered terminal.' });
      }
      if (!Number.isInteger(idleTimeout) ||
          !(idleTimeout === 0 || (idleTimeout >= 60 && idleTimeout <= 3600))) {
        return response(400, { error: 'Choose disabled or a timeout from 60 to 3600 seconds.' });
      }
      const { data: result, error: settingError } = await ownerClient.rpc('cashier_terminal_set_idle_timeout', {
        p_terminal: terminalId,
        p_idle_timeout_seconds: idleTimeout,
      });
      if (settingError) throw settingError;
      return response(200, { result });
    }

    if (action === 'revoke') {
      const terminalId = typeof data.terminal_id === 'string' ? data.terminal_id : '';
      if (!/^[0-9a-f-]{36}$/i.test(terminalId)) return response(400, { error: 'Choose a registered terminal.' });
      const { data: revoked, error: revokeError } = await admin.rpc('cashier_terminal_revoke', {
        p_owner: ownerId, p_terminal: terminalId,
      });
      if (revokeError) throw revokeError;
      const authUserId = (revoked as Record<string, unknown> | null)?.auth_user_id;
      if (typeof authUserId === 'string') {
        await admin.auth.admin.updateUserById(authUserId, { ban_duration: '876000h' });
      }
      return response(200, { result: revoked });
    }
    return response(400, { error: 'Unsupported terminal action.' });
  } catch (error) {
    if (createdAuthUser) {
      try { await createClient(Deno.env.get('SUPABASE_URL')!, runtimeKey('SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS'), { auth: { persistSession: false } }).auth.admin.deleteUser(createdAuthUser); } catch { /* keep details out of responses */ }
    }
    const failure = error && typeof error === 'object' ? error as { code?: unknown } : {};
    // Never log request bodies, pairing codes, PINs, generated credentials, or
    // arbitrary Auth error messages. Stage plus a machine error code is enough
    // for QA diagnosis.
    console.error('cashier-terminal request failed', {
      stage: operationStage,
      code: typeof failure.code === 'string' ? failure.code : 'unclassified',
    });
    if (pairingCodeConsumed) {
      return response(502, {
        error_code: 'device_setup_failed',
        error: 'Pairing code was accepted and consumed, but device setup failed. Ask the owner to issue a new code.',
      });
    }
    return response(400, {
      error_code: 'terminal_request_failed',
      error: 'Cashier terminal request could not be completed. Check the owner session and QA access.',
    });
  }
});
