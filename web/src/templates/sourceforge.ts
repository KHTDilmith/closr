/**
 * Closr — SourceForge Platform Mirror Chooser
 * Dispatches users to dedicated Windows and Android SourceForge project pages.
 */

import { CONFIG } from '../config';

export function renderSourceForgeChooserPage(): string {
  return `
    <div class="container" style="max-width: 780px; padding: 4rem 1.25rem 5rem; text-align: center;">
      <div style="display: inline-flex; align-items: center; gap: 0.5rem; background: var(--cyan-subtle); border: 1px solid rgba(0, 230, 215, 0.35); color: var(--cyan); font-size: 0.8rem; font-weight: 700; letter-spacing: 0.06em; padding: 0.35rem 1rem; border-radius: 9999px; margin-bottom: 1.5rem; text-transform: uppercase;">
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5"><polyline points="20 6 9 17 4 12"/></svg>
        Official Global CDN Mirror
      </div>

      <h1 style="font-size: clamp(2rem, 4.5vw, 2.8rem); font-weight: 800; letter-spacing: -0.03em; color: var(--white); margin-bottom: 1rem;">
        Select Your Platform on SourceForge
      </h1>

      <p style="font-size: 1.05rem; color: var(--silver); margin-bottom: 3rem; line-height: 1.6;">
        Closr distributes dedicated packages on SourceForge with verified cryptographic digests and high-speed global mirror routing.
      </p>

      <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 1.75rem; text-align: left; margin-bottom: 3rem;">
        <!-- Windows Project Card -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 2rem; display: flex; flex-direction: column; box-shadow: var(--shadow-card);">
          <div style="display: flex; align-items: center; gap: 0.85rem; margin-bottom: 1.25rem;">
            <div style="width: 48px; height: 48px; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.3); border-radius: 12px; display: flex; align-items: center; justify-content: center; color: var(--emerald);">
              <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="3" width="8" height="8"/><rect x="13" y="3" width="8" height="8"/><rect x="3" y="13" width="8" height="8"/><rect x="13" y="13" width="8" height="8"/></svg>
            </div>
            <div>
              <h2 style="font-size: 1.25rem; font-weight: 800; color: var(--white);">Closr for Windows</h2>
              <span style="font-size: 0.8rem; color: var(--silver);">Windows 10/11 (x64)</span>
            </div>
          </div>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5; margin-bottom: 1.5rem;">
            Inno Setup installer (.exe) and portable package (.zip) with tray integration and Explorer context menus.
          </p>
          <div style="margin-top: auto;">
            <a href="${CONFIG.sourceforgeWindowsUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-primary" style="width: 100%; font-size: 0.92rem; padding: 0.75rem; justify-content: center;">
              <span>Open SourceForge Windows &rarr;</span>
            </a>
          </div>
        </div>

        <!-- Android Project Card -->
        <div style="background: var(--card); border: 1px solid var(--border); border-radius: 16px; padding: 2rem; display: flex; flex-direction: column; box-shadow: var(--shadow-card);">
          <div style="display: flex; align-items: center; gap: 0.85rem; margin-bottom: 1.25rem;">
            <div style="width: 48px; height: 48px; background: var(--cyan-subtle); border: 1px solid rgba(0, 230, 215, 0.3); border-radius: 12px; display: flex; align-items: center; justify-content: center; color: var(--cyan);">
              <svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="5" y="2" width="14" height="20" rx="2" ry="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>
            </div>
            <div>
              <h2 style="font-size: 1.25rem; font-weight: 800; color: var(--white);">Closr for Android</h2>
              <span style="font-size: 0.8rem; color: var(--silver);">Android 8.0+ (arm64-v8a)</span>
            </div>
          </div>
          <p style="color: var(--silver); font-size: 0.88rem; line-height: 1.5; margin-bottom: 1.5rem;">
            Official signed release APK with Android Share Sheet integration, MediaStore scan, and foreground Wi-Fi locks.
          </p>
          <div style="margin-top: auto;">
            <a href="${CONFIG.sourceforgeAndroidUrl}" target="_blank" rel="noopener noreferrer" class="btn btn-secondary" style="width: 100%; font-size: 0.92rem; padding: 0.75rem; justify-content: center; border-color: rgba(0, 230, 215, 0.4);">
              <span>Open SourceForge Android &rarr;</span>
            </a>
          </div>
        </div>
      </div>

      <div style="font-size: 0.85rem; color: var(--silver);">
        Prefer direct downloads? <a href="/#get-beside" style="color: var(--emerald); text-decoration: underline;">Return to official download cards</a>
      </div>
    </div>
  `;
}
