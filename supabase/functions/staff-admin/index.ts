import { createClient } from 'npm:@supabase/supabase-js@2.57.4';
import {
  employeeInvitationUserMetadata,
  existingInviteMessage,
  findAuthUserByEmail,
  isPendingStaffInvite,
} from './guards.ts';
import { staffAuthRedirectsForProject } from './redirects.ts';

type AuthDirectoryClient = {
  auth: {
    admin: {
      listUsers: (options: { page: number; perPage: number }) => Promise<{
        data: { users: Array<{
          id: string;
          email?: string | null;
          invited_at?: string | null;
          email_confirmed_at?: string | null;
          banned_until?: string | null;
          user_metadata?: Record<string, unknown> | null;
        }> };
        error: Error | null;
      }>;
    };
  };
};

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Vary': 'Origin',
};
function authRedirects() {
  const projectUrl = Deno.env.get('SUPABASE_URL');
  if (!projectUrl) throw new Error('Supabase project URL is unavailable');
  return staffAuthRedirectsForProject(projectUrl);
}

function response(status: number, value: Record<string, unknown>) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

function keyFrom(name: string, mapName: string): string {
  const raw = Deno.env.get(mapName);
  if (raw) {
    try {
      const keys = JSON.parse(raw);
      if (typeof keys.default === 'string') return keys.default;
    } catch (_) {
      // Fall through to the legacy environment value.
    }
  }
  const legacy = Deno.env.get(name);
  if (!legacy) throw new Error('Required Supabase runtime key is unavailable');
  return legacy;
}

function normalizedEmail(value: unknown): string {
  if (typeof value !== 'string') throw new Error('Valid email required');
  const email = value.trim().toLowerCase();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new Error('Valid email required');
  }
  return email;
}

function staffId(value: unknown): string {
  if (typeof value !== 'string' ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value)) {
    throw new Error('Valid staff user id required');
  }
  return value;
}

function cleanMessage(error: unknown): string {
  if (error instanceof Error) {
    const msg = error.message;
    if (/duplicate key|already registered|email.*exists/i.test(msg)) return 'This email is already in use.';
    if (/database error saving new user|customers_phone_key|unexpected_failure/i.test(msg)) {
      return 'Auth could not confirm account creation. Check Employee Management before retrying; do not send a second invitation until the account state is verified.';
    }
    if (/email address not authorized/i.test(msg)) return 'Email delivery does not authorize this recipient.';
    if (/over_email_send_rate_limit|too many requests|rate limit/i.test(msg)) return 'Auth email rate limit reached; invitation was not confirmed.';
    if (/job title/i.test(msg)) return 'Employee job title is required.';
    if (/owner account is protected/i.test(msg)) return 'Owner account changes are protected.';
    if (/active owner required|unauthorized|invalid jwt/i.test(msg)) return 'Active owner authorization required.';
    if (/branch/i.test(msg)) return 'Choose an active branch for this employee.';
    if (/staff not found/i.test(msg)) return 'Employee record not found.';
    if (/permission/i.test(msg)) return 'The requested permissions are not supported.';
    if (/email/i.test(msg)) return 'Please check the email address and try again.';
  }
  return 'The staff request could not be confirmed. Check Employee Management before retrying; review Auth delivery settings only if no account appears.';
}

async function allAuthUsers(admin: AuthDirectoryClient) {
  const users = [];
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 500 });
    if (error) throw error;
    users.push(...data.users);
    if (data.users.length < 500) break;
  }
  return users;
}

async function authUserByEmail(admin: AuthDirectoryClient, email: string) {
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 500 });
    if (error) throw error;
    const found = findAuthUserByEmail(data.users, email);
    if (found) return found;
    if (data.users.length < 500) return undefined;
  }
  throw new Error('Auth email lookup exceeded the QA account paging limit');
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return response(405, { error: 'POST required' });

  let invitationWasSent = false;
  let previousEmail: string | null = null;
  let targetForEmailChange: string | null = null;
  let action = 'unknown';
  let stage = 'request';
  try {
    const rawBody = await req.text();
    if (rawBody.length > 96_000) return response(413, { error: 'Request is too large.' });
    const body = JSON.parse(rawBody);
    action = String(body.action ?? '');
    const data = body.data && typeof body.data === 'object' ? body.data : {};
    const authorization = req.headers.get('Authorization') ?? '';
    const token = authorization.startsWith('Bearer ') ? authorization.slice(7) : '';
    if (!token) return response(401, { error: 'Authentication required.' });

    stage = 'runtime configuration';
    const url = Deno.env.get('SUPABASE_URL');
    if (!url) throw new Error('Supabase runtime URL is unavailable');
    const publishable = keyFrom('SUPABASE_ANON_KEY', 'SUPABASE_PUBLISHABLE_KEYS');
    const secret = keyFrom('SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS');
    const userClient = createClient(url, publishable, {
      global: { headers: { Authorization: `Bearer ${token}` } },
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const admin = createClient(url, secret, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    stage = 'verify owner session';
    const { data: authData, error: authError } = await userClient.auth.getUser(token);
    if (authError || !authData.user) return response(401, { error: 'Authentication required.' });
    const actorId = authData.user.id;
    stage = 'check owner role';
    const { data: isOwner, error: ownerError } = await userClient.rpc('staff_admin_owner_check');
    if (ownerError || isOwner !== true) return response(403, { error: 'Active owner authorization required.' });

    if (action === 'list') {
      stage = 'list Auth employee profiles';
      const { data: result, error } = await admin.rpc('staff_admin_apply', {
        p_actor: actorId, p_action: 'list', p_data: {},
      });
      if (error) throw error;
      stage = 'list operational workers and branches';
      const { data: operational, error: operationalError } = await admin.rpc('operational_staff_admin_apply', {
        p_actor: actorId, p_action: 'list', p_data: {},
      });
      if (operationalError) throw operationalError;
      stage = 'list Auth users';
      const authUsers = await allAuthUsers(admin);
      const emailById = new Map(authUsers.map((user) => [user.id, user.email ?? '']));
      const staff = Array.isArray(result.staff) ? result.staff : [];
      const hydrated = await Promise.all(staff.map(async (row: Record<string, unknown>) => {
        const id = String(row.user_id);
        let avatarUrl = '';
        if (typeof row.avatar_path === 'string' && row.avatar_path) {
          stage = 'sign employee avatar URL';
          const signed = await admin.storage.from('staff-profile-avatars').createSignedUrl(row.avatar_path, 900);
          if (!signed.error) avatarUrl = signed.data.signedUrl;
        }
        const user = authUsers.find((item) => item.id === id);
        const bannedUntil = (user as { banned_until?: string | null } | undefined)?.banned_until;
        return {
          ...row,
          email: emailById.get(id) ?? '',
          email_confirmed: Boolean(user?.email_confirmed_at),
          auth_banned: Boolean(bannedUntil && Date.parse(bannedUntil) > Date.now()),
          avatar_url: avatarUrl,
        };
      }));
      return response(200, {
        ...result,
        staff: hydrated,
        operational_workers: Array.isArray(operational?.workers) ? operational.workers : [],
      });
    }

    const operationalActions = new Set([
      'operational_create', 'operational_update', 'operational_archive',
      'operational_reactivate', 'operational_link', 'operational_set_service_rule',
    ]);
    if (operationalActions.has(action)) {
      // The UI/API uses `operational_link` while the database command is
      // intentionally named `link_auth`. Keep the public action stable and
      // translate it explicitly at the trusted edge boundary.
      const opAction = action === 'operational_link'
        ? 'link_auth'
        : action.replace('operational_', '');
      let opData: Record<string, unknown> = { ...data };
      if (action === 'operational_link') {
        const email = normalizedEmail(data.email);
        const users = await allAuthUsers(admin);
        const existing = users.find((user) => (user.email ?? '').trim().toLowerCase() === email);
        if (!existing) throw new Error('An existing active employee account with branch access is required');
        opData = { ...data, linked_auth_user_id: existing.id };
        delete opData.email;
      }
      stage = 'run operational worker command';
      const { data: result, error } = await admin.rpc('operational_staff_admin_apply', {
        p_actor: actorId, p_action: opAction, p_data: opData,
      });
      if (error) {
        const message = error.message ?? '';
        const reason = message.includes('Idempotency request id required') ? 'missing_request_id' :
          message.includes('Immutable worker request') ? 'request_id_reused_with_different_payload' :
          message.includes('Unsupported operational worker action') ? 'unsupported_database_action' :
          message.includes('Active branch required') ? 'active_branch_required' :
          message.includes('An existing active employee account with branch access is required') ? 'linked_user_branch_access_required' :
          message.includes('Operational worker not found') ? 'worker_not_found' :
          message.includes('Name and job title are required') ? 'name_and_title_required' : 'other_validation';
        console.error(JSON.stringify({
          event: 'staff-admin-operational-command-failure',
          public_action: action,
          rpc_action: opAction,
          error_code: error.code ?? null,
          validation_reason: reason,
          has_request_id: typeof opData.request_id === 'string',
          has_worker_id: typeof opData.worker_id === 'string',
          has_linked_auth_user_id: typeof opData.linked_auth_user_id === 'string',
        }));
        throw error;
      }
      return response(200, { result });
    }

    if (action === 'invite') {
      const email = normalizedEmail(data.email);
      const name = String(data.full_name ?? '').trim();
      const phone = String(data.phone ?? '').trim();
      const title = String(data.job_title ?? '').trim();
      const role = String(data.role ?? 'employee');
      const branches = Array.isArray(data.branch_ids) ? data.branch_ids : [];
      if (name.length < 2 || name.length > 120) throw new Error('Employee name must contain 2 to 120 characters');
      if (!title || title.length > 120) throw new Error('Employee job title is required');
      if (!['employee', 'manager'].includes(role)) throw new Error('Unsupported employee role');
      if (branches.length === 0) throw new Error('At least one active branch is required');
      const salary = Number(data.salary ?? 0);
      const commission = Number(data.commission_percent ?? 0);
      if (!Number.isFinite(salary) || salary < 0 || !Number.isFinite(commission) || commission < 0 || commission > 100) {
        throw new Error('Invalid salary or commission');
      }

      // Make retries safe after an uncertain browser response. An Auth user is
      // never invited twice, and we do not attach an existing customer/login to
      // employee permissions implicitly.
      stage = 'check existing Auth account';
      const existingUser = await authUserByEmail(admin, email);
      if (existingUser) {
        const { data: employeeList, error: listError } = await admin.rpc('staff_admin_apply', {
          p_actor: actorId, p_action: 'list', p_data: {},
        });
        if (listError) throw listError;
        const staffRows = Array.isArray(employeeList?.staff) ? employeeList.staff : [];
        const hasStaffProfile = staffRows.some((row: Record<string, unknown>) => row.user_id === existingUser.id);
        if (!hasStaffProfile && isPendingStaffInvite(existingUser)) {
          stage = 'resume pending employee profile';
          const { data: resumed, error: resumeError } = await admin.rpc('staff_admin_apply', {
            p_actor: actorId,
            p_action: 'create',
            p_data: { ...data, email, user_id: existingUser.id },
          });
          if (resumeError) throw resumeError;
          return response(200, {
            result: resumed,
            invitation_sent: false,
            message: 'The existing pending invitation was linked to the employee profile. No second email was sent.',
          });
        }
        return response(409, {
          error: existingInviteMessage(existingUser, hasStaffProfile),
        });
      }

      stage = 'send employee invitation';
      const redirects = authRedirects();
      const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
        // This marker is only used by the auth.users profile trigger to avoid
        // creating a customer record for staff. It grants no employee access;
        // staff access is still created by the owner-checked RPC below.
        data: employeeInvitationUserMetadata(name, phone),
        redirectTo: redirects.invite,
      });
      if (inviteError || !invited.user) throw inviteError ?? new Error('Invite failed');
      const invitedUserId = invited.user.id;
      invitationWasSent = true;
      stage = 'save employee profile';
      const { data: created, error: createError } = await admin.rpc('staff_admin_apply', {
        p_actor: actorId,
        p_action: 'create',
        p_data: { ...data, email, user_id: invitedUserId },
      });
      if (createError) throw createError;
      return response(200, { result: created, message: 'Supabase accepted the invitation request. The employee is pending email confirmation; verify inbox delivery.' });
    }

    const target = staffId(data.user_id);
    if (action === 'update') {
      let emailChanged = false;
      if (typeof data.email === 'string' && data.email.trim()) {
        const email = normalizedEmail(data.email);
        const targetUser = await admin.auth.admin.getUserById(target);
        if (targetUser.error || !targetUser.data.user) throw targetUser.error ?? new Error('Staff not found');
        previousEmail = targetUser.data.user.email ?? null;
        if (previousEmail?.toLowerCase() !== email) {
          if (data.verified_new_email !== true) throw new Error('Email change requires owner verification attestation');
          targetForEmailChange = target;
          const changed = await admin.auth.admin.updateUserById(target, { email });
          if (changed.error) throw changed.error;
          emailChanged = true;
        }
      }
      const { data: result, error } = await admin.rpc('staff_admin_apply', {
        p_actor: actorId,
        p_action: 'update',
        p_data: { ...data, email: undefined, verified_new_email: undefined },
      });
      if (error) {
        if (emailChanged && previousEmail) await admin.auth.admin.updateUserById(target, { email: previousEmail });
        throw error;
      }
      if (emailChanged) {
        const { error: auditError } = await admin.rpc('staff_admin_apply', {
          p_actor: actorId, p_action: 'email_change',
          p_data: { user_id: target, details: { confirmation_attested_by_owner: true } },
        });
        if (auditError) {
          return response(207, {
            result,
            email_changed: true,
            warning: 'Employee data was saved, but the email-change audit record needs review.',
          });
        }
      }
      return response(200, { result, email_changed: emailChanged });
    }

    if (action === 'reset_password') {
      const authUser = await admin.auth.admin.getUserById(target);
      if (authUser.error || !authUser.data.user?.email) throw authUser.error ?? new Error('Staff email unavailable');
      const redirects = authRedirects();
      const { error } = await admin.auth.resetPasswordForEmail(authUser.data.user.email, { redirectTo: redirects.recovery });
      if (error) throw error;
      const { error: auditError } = await admin.rpc('staff_admin_apply', {
        p_actor: actorId, p_action: 'password_reset',
        p_data: { user_id: target, details: { link_sent: true } },
      });
      if (auditError) {
        return response(207, {
          reset_requested: true,
          warning: 'Reset was requested, but the audit record needs review.',
        });
      }
      return response(200, { reset_requested: true, message: 'Password reset email requested. No password or reset token was returned.' });
    }

    const dbAction = action === 'delete' ? 'delete' : action;
    if (!['deactivate', 'reactivate', 'archive', 'delete'].includes(dbAction)) {
      return response(400, { error: 'Unsupported staff action.' });
    }
    if (dbAction === 'reactivate') {
      const cleared = await admin.auth.admin.updateUserById(target, { ban_duration: 'none' });
      if (cleared.error) throw cleared.error;
      const { data: result, error } = await admin.rpc('staff_admin_apply', {
        p_actor: actorId, p_action: 'reactivate', p_data: { user_id: target },
      });
      if (error) {
        await admin.auth.admin.updateUserById(target, { ban_duration: '876000h' });
        throw error;
      }
      return response(200, { result });
    }
    const { data: result, error } = await admin.rpc('staff_admin_apply', {
      p_actor: actorId, p_action: dbAction, p_data: { user_id: target },
    });
    if (error) throw error;
    const banned = await admin.auth.admin.updateUserById(target, { ban_duration: '876000h' });
    if (banned.error) {
      // `is_active=false` is the authoritative access gate in RLS and RPCs;
      // report this secondary Auth-ban issue without re-enabling the user.
      return response(207, { result, warning: 'App access is blocked by the inactive staff profile; Auth ban could not be updated.' });
    }
    return response(200, { result });
  } catch (error) {
    const safeError = error && typeof error === 'object'
      ? error as { name?: unknown; status?: unknown; code?: unknown }
      : {};
    // Log only the action/stage and machine-readable error metadata. Never log
    // request bodies, emails, auth tokens, employee PINs, or raw error text.
    console.error(JSON.stringify({
      event: 'staff-admin-failure',
      action,
      stage,
      error_name: typeof safeError.name === 'string' ? safeError.name : 'Error',
      error_status: typeof safeError.status === 'number' ? safeError.status : null,
      error_code: typeof safeError.code === 'string' ? safeError.code : null,
    }));
    if (targetForEmailChange && previousEmail) {
      // Best-effort rollback after a partial email update; never log either address.
      try {
        const url = Deno.env.get('SUPABASE_URL')!;
        const secret = keyFrom('SUPABASE_SERVICE_ROLE_KEY', 'SUPABASE_SECRET_KEYS');
        const admin = createClient(url, secret, { auth: { autoRefreshToken: false, persistSession: false } });
        await admin.auth.admin.updateUserById(targetForEmailChange, { email: previousEmail });
      } catch (_) { /* The inactive staff gate remains the fallback. */ }
    }
    return response(invitationWasSent ? 207 : 400, {
      error: invitationWasSent
        ? 'The invitation email was sent, but the employee profile still needs to be saved. Retry with the same email; the pending invitation will be linked without sending another email.'
        : cleanMessage(error),
    });
  }
});
