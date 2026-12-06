export type AuthUserSummary = {
  id: string;
  email?: string | null;
  invited_at?: string | null;
  email_confirmed_at?: string | null;
  user_metadata?: Record<string, unknown> | null;
};

/** The marker only changes Auth trigger profile provisioning, never staff authority. */
export function employeeInvitationUserMetadata(
  fullName: string,
  phone: string,
): Record<string, string> {
  return {
    full_name: fullName,
    phone,
    sabiha_auth_flow: 'staff_invite',
  };
}

/** Exact, normalized comparison used before sending a staff invitation. */
export function findAuthUserByEmail(
  users: readonly AuthUserSummary[],
  requestedEmail: string,
): AuthUserSummary | undefined {
  const normalized = requestedEmail.trim().toLowerCase();
  if (!normalized) return undefined;
  return users.find((user) => (user.email ?? '').trim().toLowerCase() === normalized);
}

/** Distinguishes safe retry guidance without exposing account details. */
export function existingInviteMessage(
  user: AuthUserSummary,
  hasStaffProfile: boolean,
): string {
  if (hasStaffProfile) {
    return 'Employee account already exists. No duplicate invitation was sent.';
  }
  if (isPendingStaffInvite(user)) {
    return 'A pending Auth invitation already exists without a confirmed employee profile. No duplicate invitation was sent; review the existing invitation before retrying.';
  }
  return 'An Auth account already uses this email. No invitation was sent; use the reviewed employee account flow instead of creating a duplicate.';
}

/** A retry candidate must be an unconfirmed Auth invitation, not a customer signup. */
export function isPendingStaffInvite(user: AuthUserSummary): boolean {
  return Boolean(
    user.invited_at &&
    !user.email_confirmed_at &&
    user.user_metadata?.sabiha_auth_flow === 'staff_invite'
  );
}
