-- Beside Pro License Server — Cloudflare D1 (SQLite) Schema
-- Run with: npx wrangler d1 execute beside-licenses-db --file=./schema.sql

CREATE TABLE IF NOT EXISTS licenses (
    license_key TEXT PRIMARY KEY,
    license_id TEXT NOT NULL UNIQUE,
    customer_email TEXT,
    tier TEXT NOT NULL DEFAULT 'pro',
    max_devices INTEGER NOT NULL DEFAULT 3,
    revoked INTEGER NOT NULL DEFAULT 0,
    expires_at INTEGER,
    source TEXT NOT NULL DEFAULT 'direct',
    created_at INTEGER NOT NULL,
    last_gumroad_verified_at INTEGER,
    reclaim_count INTEGER NOT NULL DEFAULT 0,
    reclaim_window_start INTEGER,
    organization TEXT
);

CREATE TABLE IF NOT EXISTS device_activations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    license_key TEXT NOT NULL,
    device_fingerprint TEXT NOT NULL,
    device_name TEXT NOT NULL,
    device_type TEXT NOT NULL DEFAULT 'laptop',
    activated_at INTEGER NOT NULL,
    last_seen_at INTEGER,
    FOREIGN KEY (license_key) REFERENCES licenses(license_key) ON DELETE CASCADE,
    UNIQUE(license_key, device_fingerprint)
);

CREATE INDEX IF NOT EXISTS idx_activations_license_key
    ON device_activations(license_key);

CREATE INDEX IF NOT EXISTS idx_activations_fingerprint
    ON device_activations(device_fingerprint);

CREATE TABLE IF NOT EXISTS activation_audit_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    license_key TEXT NOT NULL,
    action TEXT NOT NULL,
    device_fingerprint TEXT,
    device_name TEXT,
    ip_hash TEXT,
    created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_audit_license_key
    ON activation_audit_log(license_key);

CREATE TABLE IF NOT EXISTS reviews (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    rating INTEGER NOT NULL CHECK (rating >= 1 AND rating <= 5),
    sentiment TEXT NOT NULL CHECK (sentiment IN ('positive', 'neutral', 'negative')),
    review_text TEXT,
    author_name TEXT,
    platform TEXT NOT NULL CHECK (platform IN ('windows', 'android', 'other')),
    app_version TEXT NOT NULL,
    allow_website_display INTEGER NOT NULL DEFAULT 1 CHECK (allow_website_display IN (0, 1)),
    is_approved INTEGER NOT NULL DEFAULT 0 CHECK (is_approved IN (0, 1)),
    created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_reviews_approved
    ON reviews(is_approved, allow_website_display, created_at DESC);


CREATE INDEX IF NOT EXISTS idx_licenses_organization ON licenses(organization);
CREATE INDEX IF NOT EXISTS idx_audit_created_at ON activation_audit_log(created_at);
