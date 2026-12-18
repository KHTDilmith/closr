-- Beside Pro Licensing — Migration 0002: Device Sync, Device Types & Audit Log
-- For remote production execution:
-- npx wrangler d1 execute beside-licenses-db --remote --file=./migrations/0002_devices_and_sync.sql

-- 1. Add device_type and last_seen_at to device_activations
ALTER TABLE device_activations ADD COLUMN device_type TEXT NOT NULL DEFAULT 'laptop';
ALTER TABLE device_activations ADD COLUMN last_seen_at INTEGER;

-- 2. Add last_gumroad_verified_at and reclaim tracking to licenses
ALTER TABLE licenses ADD COLUMN last_gumroad_verified_at INTEGER;
ALTER TABLE licenses ADD COLUMN reclaim_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE licenses ADD COLUMN reclaim_window_start INTEGER;

-- 3. Audit log for deactivations, reclaims, and revocations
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
