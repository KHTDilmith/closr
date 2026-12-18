/**
 * Tyranox / Closr — Centralized External Links
 *
 * Legacy v0.3.0 clients call `beside-license-worker.khthisald.workers.dev` and
 * `github.com/thisma-labs/beside` for activation and update checks. Keep those
 * routes working until new Tyranox/Closr URLs are provided.
 */
export const LINKS = {
  // TODO: website domain <fill in>
  siteUrl: 'https://beside-license-worker.khthisald.workers.dev',
  appRepoUrl: 'https://github.com/TyranoxHQ/closr',
  supportRepoUrl: 'https://github.com/TyranoxHQ/closr',
  windowsSupportRepoUrl: 'https://github.com/TyranoxHQ/closr',
  androidSupportRepoUrl: 'https://github.com/TyranoxHQ/closr',
  releasesSourceRepo: 'TyranoxHQ/closr',
  // TODO: replace with new SourceForge Windows URL if applicable.
  sourceforgeWindowsUrl: 'https://sourceforge.net/projects/beside-windows',
  // TODO: replace with new SourceForge Android URL if applicable.
  sourceforgeAndroidUrl: 'https://sourceforge.net/projects/beside-android',
  // TODO: replace with new itch.io URL if applicable.
  itchStoreUrl: 'https://thisma-labs.itch.io/beside',
  // TODO: replace with new Gumroad URL if applicable.
  gumroadStoreUrl: 'https://thismalabs.gumroad.com/l/beside-pro',
  privacyEmail: 'khthisald@gmail.com',
  // TODO: support email <fill in>
  supportEmail: 'khthisald@gmail.com',
} as const;
