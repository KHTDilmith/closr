-- Closr Pro Licensing — Migration 0004: Team / organization licenses & audit indexes
-- npx wrangler d1 execute beside-licenses-db --remote --file=./migrations/0004_teams_and_audit_indexes.sql
ALTER TABLE licenses ADD COLUMN organization TEXT;
CREATE INDEX IF NOT EXISTS idx_licenses_organization ON licenses(organization);
CREATE INDEX IF NOT EXISTS idx_audit_created_at ON activation_audit_log(created_at);
