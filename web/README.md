# Beside Pro — Cloudflare Worker + D1 License Server

Zero-cost, serverless Ed25519 license activation backend for **Beside Pro**, running on the **Cloudflare Workers + D1 SQLite Free Tier** (100,000 requests/day, 5 GB D1 storage, $0/month).

---

## 1. How the Cryptographic Anti-Copy License Works

1. **Asymmetric Ed25519 Signing**:
   - The 32-byte Ed25519 **private key seed** lives **only** in Cloudflare Worker Secrets (`VENDOR_PRIVATE_KEY_SEED_HEX`) or offline on your admin workstation.
   - The Beside Rust core (`core/src/identity/license.rs`) embeds **only** the 32-byte Ed25519 **public key** (`VENDOR_PUBLIC_KEY_BYTES`).
2. **Hardware Identity Binding**:
   - Every Beside installation generates a hardware-bound TLS 1.3 keypair (`device_key.enc`) and a 64-character SHA-256 SPKI fingerprint (`device_fingerprint`).
   - When activating a license key (`BESIDE-PRO-XXXX-XXXX-XXXX`, Gumroad key, or Lemon Squeezy key), the app sends `(license_key, device_fingerprint)` to `POST /api/v1/activate`.
   - The Worker checks `max_devices` (default `3` devices per license) in Cloudflare D1 and returns a signed `ProLicenseCert` (`license.json`) over canonical message:
     ```text
     BESIDE-LICENSE-v1:<license_id>:<device_fingerprint>:pro:<issued_at>:<expires_at_or_0>
     ```
   - Even if a user copies `license.json` to another PC or phone, the Rust core immediately rejects it because `cert.device_fingerprint != local_device_fingerprint`.

---

## 2. Generating Your Vendor Keypair

Use `beside-cli` to generate a fresh Ed25519 vendor keypair:

```powershell
cargo run -p beside-cli -- generate-vendor-keypair
```

1. Copy the printed `VENDOR_PUBLIC_KEY_BYTES` array into `core/src/identity/license.rs` before building your production release binaries.
2. Save the printed 64-char hex `Private Key Seed` into your Cloudflare Worker secret (`VENDOR_PRIVATE_KEY_SEED_HEX`).

---

## 3. Deploying to Cloudflare Workers + D1 ($0/month Free Tier)

```bash
cd web
npm install

# 1. Authenticate with Cloudflare
npx wrangler login

# 2. Create the D1 SQLite database
npx wrangler d1 create beside-licenses-db
# Copy the returned `database_id` into `wrangler.toml`

# 3. Apply the schema to D1
npx wrangler d1 execute beside-licenses-db --remote --file=./schema.sql

# 4. Configure secrets
npx wrangler secret put VENDOR_PRIVATE_KEY_SEED_HEX
npx wrangler secret put ADMIN_API_TOKEN

# Optional: Connect Gumroad and/or Lemon Squeezy for automatic storefront verification
npx wrangler secret put GUMROAD_PRODUCT_ID
npx wrangler secret put LEMONSQUEEZY_API_KEY

# 5. Deploy Worker
npx wrangler deploy
```

---

## 4. Issuing Direct Keys or Offline Certificates

### Option A: Issue a License Key via Worker Admin API (for itch.io / direct sales)
```bash
curl -X POST https://license.beside.app/api/v1/admin/issue \
  -H "Authorization: Bearer <YOUR_ADMIN_API_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"customer_email": "buyer@example.com", "max_devices": 3, "source": "itchio"}'
```

### Option B: Sign an Offline Certificate Directly via `beside-cli` (Zero Network Needed)
```powershell
cargo run -p beside-cli -- sign-offline-license `
  --seed-hex <YOUR_64_CHAR_PRIVATE_SEED_HEX> `
  --license-id LIC-OFFLINE-001 `
  --device-fingerprint <USER_64_CHAR_SPKI_FINGERPRINT>
```
The user can paste the resulting JSON directly into the **Upgrade to Beside Pro** sheet in the app without needing internet access.
