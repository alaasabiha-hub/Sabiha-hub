import {
  employeeInvitationUserMetadata,
  existingInviteMessage,
  findAuthUserByEmail,
  isPendingStaffInvite,
} from '../staff-admin/guards.ts';

Deno.test('staff invite detects existing email without case or whitespace duplicates', () => {
  const existing = {
    id: 'qa-auth-user',
    email: 'Manager-QA@example.invalid',
    invited_at: '2026-12-02T00:00:00Z',
    email_confirmed_at: null,
    user_metadata: { sabiha_auth_flow: 'staff_invite' },
  };
  if (findAuthUserByEmail([existing], ' manager-qa@EXAMPLE.invalid ') !== existing) {
    throw new Error('normalized email lookup did not find the existing account');
  }
  if (findAuthUserByEmail([existing], 'other@example.invalid')) {
    throw new Error('email lookup returned a different account');
  }
  if (!existingInviteMessage(existing, false).includes('No duplicate invitation was sent')) {
    throw new Error('pending invitation must not be resent');
  }
  if (!existingInviteMessage(existing, true).includes('Employee account already exists')) {
    throw new Error('existing employee account must not be invited again');
  }
});

Deno.test('staff invitation metadata marks only the auth customer-profile path', () => {
  const metadata = employeeInvitationUserMetadata('QA manager', '+201000000000');
  if (metadata.sabiha_auth_flow !== 'staff_invite') {
    throw new Error('staff invite must be distinguishable when invited_at is not yet populated');
  }
  if ('role' in metadata || 'permissions' in metadata || 'branch_ids' in metadata) {
    throw new Error('Auth metadata must never assign staff role, permissions, or branches');
  }
});

Deno.test('only an unconfirmed Auth invite with the invitation marker can resume profile creation', () => {
  const pendingInvite = {
    id: 'qa-auth-user',
    email: 'manager@example.invalid',
    invited_at: '2026-12-02T00:00:00Z',
    email_confirmed_at: null,
    user_metadata: { sabiha_auth_flow: 'staff_invite' },
  };
  if (!isPendingStaffInvite(pendingInvite)) throw new Error('pending invite should resume without another email');
  if (isPendingStaffInvite({ ...pendingInvite, invited_at: null })) throw new Error('customer signup cannot be treated as invite');
  if (isPendingStaffInvite({ ...pendingInvite, email_confirmed_at: '2026-12-02T01:00:00Z' })) throw new Error('confirmed user cannot use resume path');
  if (isPendingStaffInvite({ ...pendingInvite, user_metadata: {} })) throw new Error('unmarked Auth user cannot use resume path');
});
