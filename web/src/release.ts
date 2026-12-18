// GENERATED FROM release.json, DO NOT EDIT.

export interface ReleaseArtifact {
  filename: string;
  sizeBytes: number;
  sizeDisplay: string;
  sha256: string;
  target: string;
  type: string;
}

export interface ReleaseSpec {
  version: string;
  coreVersion?: string;
  versionCode: number;
  releaseDate: string;
  channel: string;
  name: string;
  tagline: string;
  shortDescription: string;
  appId: string;
  github?: {
    owner: string;
    repo: string;
    checksumsAssetName: string;
  };
  urls: {
    website: string;
    licenseServer?: string;
    githubRepo: string;
    gumroad: string;
    itch: string;
    sourceforge: string;
  };
  artifacts: {
    windowsInstaller: ReleaseArtifact;
    windowsZip: ReleaseArtifact;
    androidApk: ReleaseArtifact;
  };
  pricing?: {
    proUsd: string;
    proTier: string;
    maxDevices: number;
  };
}

export const CURRENT_RELEASE: ReleaseSpec = {
  "version": "0.3.0",
  "versionCode": 13,
  "releaseDate": "2026-11-13",
  "channel": "stable",
  "name": "Beside",
  "tagline": "Fast. Private. Together. \u2014 Send it. It's there.",
  "shortDescription": "Direct local file, folder & text sharing between Windows and Android over Wi-Fi. Mutual TLS 1.3, zero cloud, zero accounts.",
  "appId": "com.beside.app",
  "github": {
    "owner": "thisma-labs",
    "repo": "beside",
    "checksumsAssetName": "SHA256SUMS.txt"
  },
  "urls": {
    "website": "https://beside-license-worker.khthisald.workers.dev",
    "licenseServer": "https://beside-license-worker.khthisald.workers.dev",
    "githubRepo": "https://github.com/thisma-labs/beside",
    "gumroad": "https://thismalabs.gumroad.com/l/beside-pro",
    "itch": "https://thisma-labs.itch.io/beside",
    "sourceforge": "https://sourceforge.net/projects/beside-app"
  },
  "artifacts": {
    "windowsInstaller": {
      "filename": "Closr-Setup-v0.3.1-x64.exe",
      "sizeBytes": 13783404,
      "sizeDisplay": "13.14 MB",
      "sha256": "b8ad9665145e3be75cbb0fdcdf26009ada92d625cf80a51eef48bece5ba29002",
      "target": "windows-x64",
      "type": "installer"
    },
    "windowsZip": {
      "filename": "Closr-v0.3.1-Windows-x64.zip",
      "sizeBytes": 16198894,
      "sizeDisplay": "15.45 MB",
      "sha256": "30a7dba2827cd99f099106f34043e7883f45384a993606fab8a6e890b04e4715",
      "target": "windows-x64",
      "type": "portable"
    },
    "androidApk": {
      "filename": "Beside-v0.3.0-Android-arm64.apk",
      "sizeBytes": 29265436,
      "sizeDisplay": "27.91 MB",
      "sha256": "4c8f371fe51afdaca3ad43b36ddbf1f58095ca083e2efe1fb269853b81fd0d84",
      "target": "android-arm64",
      "type": "apk"
    }
  },
  "pricing": {
    "proUsd": "$14.99",
    "proTier": "lifetime",
    "maxDevices": 3
  },
  "coreVersion": "0.3.0"
};
