const productionProjectRef = 'cujfeqsuanwxobtupxaz';
const qaProjectRef = 'aspijgoujajgyfgvdcav';

export type StaffAuthRedirects = {
  invite: string;
  recovery: string;
};

/**
 * Keep Auth callbacks bound to the project that issued them. The function is
 * deployed to Production and QA, so a production callback must never point to
 * the QA recovery host (or vice versa).
 */
export function staffAuthRedirectsForProject(
  projectUrl: string,
): StaffAuthRedirects {
  const parsed = new URL(projectUrl);
  if (parsed.protocol !== 'https:' || !parsed.hostname.endsWith('.supabase.co')) {
    throw new Error('Unsupported Auth redirect environment');
  }
  const projectRef = parsed.hostname.slice(0, -'.supabase.co'.length);
  if (projectRef === productionProjectRef) {
    return {
      invite: 'https://sabiha-hub.pages.dev/?auth=staff-invite',
      recovery: 'https://sabiha-hub.pages.dev/?auth=password-recovery',
    };
  }
  if (projectRef === qaProjectRef) {
    return {
      invite: 'https://sabiha-hub-qa-password-reset.pages.dev/staff-invite.html',
      recovery: 'https://sabiha-hub-qa-password-reset.pages.dev/',
    };
  }
  throw new Error('Auth redirect is not configured for this Supabase project');
}
