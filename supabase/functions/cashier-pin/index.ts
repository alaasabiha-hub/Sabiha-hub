import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import { cashierTerminalContextFailure } from './terminal_context_failures.ts';
import { canonicalPinPermissions, validPinPermissions } from './permissions.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info, x-cashier-pin-session',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
};
const response = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), {
  status,
  headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
});
const uuid = (value: unknown): value is string => typeof value === 'string' &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
function keyFrom(legacy: string, mapName: string): string {
  const raw = Deno.env.get(mapName);
  if (raw) {
    try { const keys = JSON.parse(raw); if (typeof keys.default === 'string') return keys.default; } catch { /* legacy below */ }
  }
  const value = Deno.env.get(legacy);
  if (!value) throw new Error('Supabase runtime key is unavailable');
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
function newPin(): string {
  // Rejection sampling avoids modulo bias; PIN is shown once to the owner.
  const limit = Math.floor(0x100000000 / 1_000_000) * 1_000_000;
  const value = new Uint32Array(1);
  do { crypto.getRandomValues(value); } while (value[0] >= limit);
  return String(value[0] % 1_000_000).padStart(6, '0');
}
Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return response(405, { error: 'POST required' });
  try {
    const raw = await req.text();
    if (raw.length > 12_000) return response(413, { error: 'Request too large.' });
    const body = JSON.parse(raw);
    const action = String(body.action ?? '');
    const data = body.data && typeof body.data === 'object' ? body.data : {};
    const bearer = req.headers.get('Authorization') ?? '';
    if (!bearer.startsWith('Bearer ')) return response(401, { error: 'Sign in to the cashier first.' });
    const url = Deno.env.get('SUPABASE_URL');
    if (!url) throw new Error('Supabase runtime URL is unavailable');
    const publishable = keyFrom('SUPABASE_ANON_KEY', 'SUPABASE_PUBLISHABLE_KEYS');
    const secret = keyFrom('SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS');
    const user = createClient(url, publishable, { global: { headers: { Authorization: bearer } }, auth: { persistSession: false, autoRefreshToken: false } });
    const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
    const token = bearer.slice('Bearer '.length);
    const { data: auth, error: authError } = await user.auth.getUser(token);
    if (authError || !auth.user) return response(401, { error: 'Your session expired. Sign in again.' });
    const actor = auth.user.id;

    if (['list', 'set', 'disable'].includes(action)) {
      const { data: owner, error: ownerError } = await user.rpc('staff_admin_owner_check');
      if (ownerError || owner !== true) return response(403, { error: 'Active owner authorization required.' });
      if (action === 'set') {
        if (!uuid(data.worker_id)) {
          console.warn('cashier-pin set rejected: invalid_worker_id');
          return response(400, { error_code: 'invalid_worker_id', error: 'Choose an operational worker.' });
        }
        // Manual PINs are accepted only when the owner explicitly chooses
        // manual setup in the authenticated owner screen. The database stores
        // only a salted verification hash; this value is returned once after
        // the write succeeds and is never logged or recoverably stored.
        const pin = typeof data.pin === 'string' ? data.pin : newPin();
        if (!/^\d{6}$/.test(pin)) {
          console.warn('cashier-pin set rejected: invalid_pin_length');
          return response(400, { error_code: 'invalid_pin_length', error: 'PIN must contain exactly six digits.' });
        }
        const permissions = data.permissions && typeof data.permissions === 'object' ? data.permissions : { cashier: true };
        if (!validPinPermissions(permissions)) {
          console.warn('cashier-pin set rejected: invalid_permissions');
          return response(400, { error_code: 'invalid_permissions', error: 'Choose supported employee permissions and valid discount limits.' });
        }
        // Store only capabilities the owner explicitly granted. This keeps an
        // approval-only PIN separate from cashier access while preserving the
        // selected discount limits for server-side enforcement.
        const pinPermissions = canonicalPinPermissions(permissions);
        const { data: result, error: setError } = await admin.rpc('cashier_pin_owner_set_recoverable', {
          p_actor: actor, p_worker: data.worker_id, p_pin: pin, p_permissions: pinPermissions,
        });
        if (setError) throw setError;
        return response(200, { result, one_time_pin: pin, notice: 'The PIN is stored as a salted verification hash and shown once. Reset it to issue a replacement.' });
      }
      if (action === 'disable') {
        if (!uuid(data.worker_id)) return response(400, { error: 'Choose an operational worker.' });
        const { data: result, error: disableError } = await admin.rpc('cashier_pin_owner_apply', {
          p_actor: actor, p_action: 'disable', p_worker: data.worker_id, p_pin: null, p_permissions: null,
        });
        if (disableError) throw disableError;
        return response(200, { result });
      }
      const { data: result, error: listError } = await admin.rpc('cashier_pin_owner_apply', {
        p_actor: actor, p_action: 'list', p_worker: null, p_pin: null, p_permissions: null,
      });
      if (listError) throw listError;
      return response(200, { result });
    }

    if (action === 'approve_discount') {
      const cashierSession = req.headers.get('x-cashier-pin-session') ?? '';
      if (cashierSession.length < 40 || cashierSession.length > 200) {
        return response(401, { error: 'The active cashier PIN session is required.' });
      }
      if (!uuid(data.branch_id) || !uuid(data.draft_id) || !uuid(data.manager_worker_id) ||
          !Number.isInteger(data.draft_version) || (data.draft_version as number) < 1 ||
          !Array.isArray(data.items) || !['fixed', 'percentage'].includes(String(data.discount_mode)) ||
          typeof data.discount_value !== 'number' || !Number.isFinite(data.discount_value) ||
          data.discount_value <= 0 || data.discount_value > 1_000_000 ||
          typeof data.reason !== 'string' || data.reason.trim().length < 5 || data.reason.trim().length > 500 ||
          typeof data.pin !== 'string' || !/^\d{4,6}$/.test(data.pin)) {
        return response(400, { error: 'Complete the manager approval details.' });
      }
      const approvalToken = randomToken();
      const { data: approved, error: approvalError } = await admin.rpc('cashier_pin_issue_discount_approval', {
        p_actor: actor,
        p_cashier_session_token: cashierSession,
        p_manager_worker: data.manager_worker_id,
        p_manager_pin: data.pin,
        p_branch: data.branch_id,
        p_draft: data.draft_id,
        p_draft_version: data.draft_version,
        p_items: data.items,
        p_vehicle_class_code: typeof data.vehicle_class_code === 'string' ? data.vehicle_class_code : null,
        p_discount_mode: data.discount_mode,
        p_discount_value: data.discount_value,
        p_reason: data.reason.trim(),
        p_token_hash: await sha256(approvalToken),
      });
      if (approvalError) throw approvalError;
      if (approved?.ok !== true) {
        return response(403, { error: approved?.locked ? 'Manager PIN is locked. Ask the owner to reset it.' :
          approved?.code === 'manager_not_authorized' ? 'This worker cannot approve discounts.' : 'Manager PIN could not be verified.' });
      }
      return response(200, {
        approval_token: approvalToken,
        approval_id: approved.approval_id,
        discount_amount: approved.discount_amount,
        expires_in_seconds: approved.expires_in_seconds,
        one_time: true,
      });
    }

    if (action === 'approve_loyalty_redemption') {
      const cashierSession = req.headers.get('x-cashier-pin-session') ?? '';
      if (cashierSession.length < 40 || cashierSession.length > 200) {
        return response(401, { error: 'The active cashier PIN session is required.' });
      }
      if (!uuid(data.branch_id) || !uuid(data.consent_id) || !uuid(data.manager_worker_id) ||
          !uuid(data.request_id) || typeof data.pin !== 'string' || !/^\d{6}$/.test(data.pin)) {
        return response(400, { error: 'A separate authorized manager PIN is required.' });
      }
      const { data: approved, error: approvalError } = await admin.rpc('approve_cashier_mixed_points_redemption', {
        p_actor: actor,
        p_cashier_session_token: cashierSession,
        p_request: data.request_id,
        p_consent: data.consent_id,
        p_manager_worker: data.manager_worker_id,
        p_manager_pin: data.pin,
        p_branch: data.branch_id,
      });
      if (approvalError) throw approvalError;
      if (approved?.ok !== true) {
        return response(403, { error: approved?.locked ? 'Manager PIN is locked. Ask the owner to reset it.' :
          approved?.code === 'approver_not_authorized' ? 'This manager is not authorized for loyalty redemption approval.' :
          approved?.code === 'cashier_cannot_approve_own_operation' ? 'The cashier cannot approve their own transaction.' :
          'Manager PIN could not be verified.' });
      }
      return response(200, { approval_id: approved.approval_id, consent_id: approved.consent_id,
        approved: true, one_time: true, payment_confirmed: false });
    }

    if (action === 'verify') {
      // The terminal session is the sole source of branch identity. Neither
      // branch_id nor worker_id is accepted from the browser for PIN login.
      if (Object.keys(data).some((key) => key !== 'pin') ||
          typeof data.pin !== 'string' || !/^\d{6}$/.test(data.pin)) {
        return response(400, { error: 'Enter the complete six-digit cashier PIN.' });
      }
      const { data: terminal, error: terminalError } = await user.rpc('cashier_terminal_context');
      const branch = terminal && typeof terminal === 'object'
        ? (terminal as Record<string, unknown>).branch_id
        : null;
      if (terminalError) {
        const failure = cashierTerminalContextFailure(terminalError.code);
        return response(failure.status, {
          error_code: failure.error_code,
          error: failure.error,
        });
      }
      if (!uuid(branch)) {
        return response(403, {
          error_code: 'terminal_not_approved',
          error: 'This paired terminal is not active.',
        });
      }
      const sessionToken = randomToken();
      const { data: issued, error: issueError } = await admin.rpc('cashier_pin_verify_and_issue', {
        p_actor: actor, p_branch: branch, p_pin: data.pin,
        p_token_hash: await sha256(sessionToken),
      });
      if (issueError) throw issueError;
      if (issued?.ok !== true) {
        return response(issued?.locked ? 429 : 401, {
          error: issued?.locked
            ? 'Too many attempts. Try again in 15 minutes.'
            : 'PIN could not be verified.',
        });
      }
      return response(200, { ...issued, session_token: sessionToken });
    }
    return response(400, { error: 'Unsupported PIN action.' });
  } catch (error) {
    // Never log or return arbitrary database error text: it may include request
    // details. Map the expected QA prerequisites to a clear, safe response.
    const failure = error && typeof error === 'object' ? error as { code?: unknown; message?: unknown } : {};
    const code = typeof failure.code === 'string' ? failure.code : '';
    const message = typeof failure.message === 'string' ? failure.message : '';
    console.error('cashier-pin request failed', code || 'unclassified');
    if (code === '22023' && message.includes('Active operational worker required')) {
      return response(409, { error: 'Activate the QA worker profile before issuing a cashier PIN.' });
    }
    if (code === '22023' && message.includes('Manager discount approval requires')) {
      return response(409, { error: 'This worker needs an active linked staff profile with discount-approval permission and access to this branch before receiving an approval PIN.' });
    }
    if (code === '22023' && message.includes('Loyalty approval requires')) {
      return response(409, { error: 'This worker needs an active linked manager profile with loyalty-approval permission and access to this branch before receiving an approval PIN.' });
    }
    if (code === '22023' && message.includes('No PIN capability selected')) {
      return response(400, { error: 'Select at least one PIN permission before issuing it.' });
    }
    if (code === '22023' && message.includes('Unsupported PIN permission fields')) {
      return response(400, { error: 'The PIN permission fields or discount limits are invalid.' });
    }
    if (code === '22023' && message.includes('Unsupported PIN permission set')) {
      return response(409, { error: 'The linked manager approval permission or branch assignment failed server validation. No PIN was saved; verify the selected worker profile and branch access.' });
    }
    if (code === '23505' && message.includes('PIN is already assigned')) {
      return response(409, { error: 'This PIN is already assigned in the branch. Retry to generate a different code; no PIN was saved.' });
    }
    if (code === '42501' || message.includes('Active owner authorization required')) {
      return response(403, { error: 'An active QA owner session is required.' });
    }
    if (code === 'PGRST301' || code === '401') {
      const failure = cashierTerminalContextFailure(code);
      return response(401, {
        error_code: failure.error_code,
        error: failure.error,
      });
    }
    if (code.startsWith('PGRST') || code.startsWith('08') || code === '53300' ||
        code === '57P01' || error instanceof TypeError) {
      const failure = cashierTerminalContextFailure(code);
      return response(503, {
        error_code: 'cashier_service_unavailable',
        error: failure.error,
      });
    }
    return response(500, {
      error: 'PIN request could not be completed. Device approval was not changed; retry shortly.',
    });
  }
});
