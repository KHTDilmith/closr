# Closr Team Mode (managed devices)

Team Mode is **invisible to personal users**. A device is only *managed* when an admin public key is installed;
without it every policy check is a no-op and no audit log is created.

## 1. Create the organisation key (once, offline)

```bash
closr generate-admin-keypair
# Private seed -> keep OFFLINE (password manager / HSM)
# Public key   -> deploy to devices as admin_pubkey.hex
```

## 2. Write a policy

```json
{
  "org_name": "Acme Corp",
  "serial": 3,
  "blocked_extensions": ["exe", "bat", "scr", "ps1"],
  "max_file_size_bytes": 2147483648,
  "max_files_per_transfer": 500,
  "allowed_peer_fingerprints": [],
  "allow_text": true,
  "max_text_chars": 5000,
  "allow_auto_accept": false,
  "quiet_hours": { "start_minute": 1320, "end_minute": 360, "utc_offset_minutes": 60 }
}
```

Unknown fields are **rejected** (a typo in a security policy must never be silently ignored).
Always **increase `serial`** for every new revision: devices refuse older policies (anti-rollback).

## 3. Sign and deploy

```bash
CLOSR_ADMIN_SEED_HEX=<seed> closr policy-sign --policy-file policy.json --out managed_policy.json
# copy admin_pubkey.hex + managed_policy.json into each device's config directory (GPO / Intune / MDM)
closr --config-dir <dir> policy-show
```

| State | Meaning |
|-------|---------|
| Unmanaged | No `admin_pubkey.hex` — personal device, nothing enforced |
| Managed | Signature verified, policy enforced |
| **Locked** | Enrolled but policy missing/invalid/rolled back — **incoming transfers are refused** (fail-closed) |

## 4. Audit

Managed devices append every offer / decision / result to `audit.jsonl` — a SHA-256 hash chain.

```bash
closr --config-dir <dir> audit-verify                    # exit code 2 if tampered
closr --config-dir <dir> audit-verify --anchor 120:<hash> # also detects tail truncation
closr --config-dir <dir> audit-export --out audit.csv     # refuses tampered logs
```

Store `head seq:hash` off-box on a schedule (SIEM / ticket / WORM storage) to make truncation detectable.

## Policy reference

| Field | Effect |
|-------|--------|
| `blocked_extensions` / `allowed_extensions` | deny list / allow-only list (case-insensitive, with or without dot) |
| `max_file_size_bytes`, `max_total_bytes_per_transfer`, `max_files_per_transfer` | size and count caps (batch manifests are checked entry by entry) |
| `allowed_peer_fingerprints` | only these SPKI SHA-256 fingerprints may send (empty = any paired peer) |
| `allow_text`, `max_text_chars` | clipboard / message controls |
| `allow_auto_accept` | `false` forces a human decision for every transfer |
| `quiet_hours` | refuse incoming transfers in a daily window (wraps midnight) |

## Smart Inbox (personal, optional)

`smart_inbox.json` in the config directory:

```json
{ "enabled": true, "by_peer": true, "by_type": true, "by_month": false,
  "custom_rules": [{ "folder": "Invoices", "extensions": ["pdf"] }] }
```

Preview: `closr inbox-preview holiday.jpg --peer "Pixel 8"`.
