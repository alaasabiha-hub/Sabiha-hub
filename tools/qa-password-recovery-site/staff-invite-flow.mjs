export function readStaffInvitation(locationLike, historyLike) {
  const fragment = new URLSearchParams((locationLike.hash || '').replace(/^#/, ''));
  const type = fragment.get('type');
  const accessToken = fragment.get('access_token');
  const errorCode = new URLSearchParams(locationLike.search || '').get('error_code');
  const isInvite = type === 'invite' && Boolean(accessToken) && !errorCode;

  if (locationLike.hash) historyLike.replaceState(null, '', locationLike.pathname);
  return isInvite ? { accessToken } : null;
}

export function validPasswordPair(password, confirmation) {
  return typeof password === 'string' && password.length >= 8 && password === confirmation;
}

export function isApprovedStaffInvitePage(origin, pathname) {
  return origin === 'https://sabiha-hub-qa-password-reset.pages.dev' &&
    (pathname === '/staff-invite.html' || pathname === '/staff-invite');
}
