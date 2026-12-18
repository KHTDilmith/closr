/**
 * Closr (by Tyranox) — Centralized Configuration & External URL Mapping
 * Single source of truth for all external endpoints, distribution channels,
 * and repository links.
 */
import { LINKS } from './links';

export interface BesideConfig {
  siteUrl: string;
  appRepoUrl: string;
  supportRepoUrl: string;
  windowsSupportRepoUrl: string;
  androidSupportRepoUrl: string;
  releasesSourceRepo: string;
  sourceforgeWindowsUrl: string;
  sourceforgeAndroidUrl: string;
  itchStoreUrl: string;
  gumroadStoreUrl: string;
  pricing: {
    proPriceUsd: string;
    proMaxDevices: number;
    proTierName: string;
  };
  assetPatterns: {
    windowsSetup: RegExp;
    windowsPortable: RegExp;
    androidApk: RegExp;
  };
}

export const CONFIG: BesideConfig = {
  siteUrl: LINKS.siteUrl,
  appRepoUrl: LINKS.appRepoUrl,
  supportRepoUrl: LINKS.supportRepoUrl,
  windowsSupportRepoUrl: LINKS.windowsSupportRepoUrl,
  androidSupportRepoUrl: LINKS.androidSupportRepoUrl,
  releasesSourceRepo: LINKS.releasesSourceRepo,
  sourceforgeWindowsUrl: LINKS.sourceforgeWindowsUrl,
  sourceforgeAndroidUrl: LINKS.sourceforgeAndroidUrl,
  itchStoreUrl: LINKS.itchStoreUrl,
  gumroadStoreUrl: LINKS.gumroadStoreUrl,
  pricing: {
    proPriceUsd: '$14.99',
    proMaxDevices: 3,
    proTierName: 'lifetime',
  },
  assetPatterns: {
    windowsSetup: /setup.*\.exe$|\.exe$/i,
    windowsPortable: /windows.*\.zip$|\.zip$/i,
    androidApk: /\.apk$/i,
  },
};

export function getEffectiveRepo(envRepo?: string): string {
  return (envRepo && envRepo.trim().length > 0) ? envRepo.trim() : CONFIG.releasesSourceRepo;
}
