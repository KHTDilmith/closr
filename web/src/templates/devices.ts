/**
 * Closr Pro — Self-Service Device Management Portal
 * Route: /devices
 */

export function renderDevicesPage(): string {
  return `
  <div class="container" style="max-width: 860px; margin: 2rem auto; padding: 0 1.25rem;">
    <!-- Portal Header -->
    <div style="text-align: center; margin-bottom: 2.5rem;">
      <div style="display: inline-flex; align-items: center; justify-content: center; width: 54px; height: 54px; border-radius: 16px; background: var(--emerald-subtle); border: 1px solid rgba(34, 197, 94, 0.3); margin-bottom: 1rem;">
        <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="var(--emerald)" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
          <rect x="2" y="3" width="20" height="14" rx="2" ry="2"/>
          <line x1="8" y1="21" x2="16" y2="21"/>
          <line x1="12" y1="17" x2="12" y2="21"/>
        </svg>
      </div>
      <h1 style="font-size: 2.2rem; font-weight: 800; letter-spacing: -0.02em; margin-bottom: 0.5rem; color: var(--white);">
        Manage Devices
      </h1>
      <p style="color: var(--silver); font-size: 1.05rem; max-width: 520px; margin: 0 auto; line-height: 1.5;">
        View your registered Closr Pro devices and free up slots anytime without needing the physical device.
      </p>
    </div>

    <!-- Alert Banner Container -->
    <div id="portal-alert" style="display: none; margin-bottom: 1.5rem; padding: 1rem 1.25rem; border-radius: 12px; font-size: 0.95rem; font-weight: 500; align-items: center; justify-content: space-between;">
      <span id="portal-alert-msg"></span>
      <button onclick="dismissAlert()" style="background: none; border: none; color: inherit; cursor: pointer; font-size: 1.2rem; line-height: 1; padding: 0 0.25rem;">&times;</button>
    </div>

    <!-- Login View (When Not Authenticated) -->
    <div id="login-section" class="card" style="background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 2.25rem 2rem; box-shadow: 0 8px 32px rgba(0,0,0,0.4);">
      <h2 style="font-size: 1.35rem; font-weight: 700; margin-bottom: 0.4rem; color: var(--white);">
        Sign in with your License
      </h2>
      <p style="color: var(--silver); font-size: 0.9rem; margin-bottom: 1.75rem; line-height: 1.5;">
        Enter your Closr Pro license key and the email address used during purchase on Gumroad.
      </p>

      <form id="login-form" onsubmit="handleLogin(event)">
        <div style="margin-bottom: 1.25rem;">
          <label for="input-license-key" style="display: block; font-size: 0.82rem; font-weight: 700; text-transform: uppercase; letter-spacing: 0.05em; color: var(--silver); margin-bottom: 0.5rem;">
            License Key
          </label>
          <input
            id="input-license-key"
            type="text"
            required
            placeholder="e.g. D7108755-707F4068-9EAEECFE-3E72FC7B"
            style="width: 100%; padding: 0.85rem 1rem; border-radius: 10px; background: var(--bg); border: 1.5px solid var(--border); color: var(--white); font-family: var(--font-mono); font-size: 0.95rem; outline: none; transition: border-color 0.2s;"
            onfocus="this.style.borderColor='var(--emerald)'"
            onblur="this.style.borderColor='var(--border)'"
          />
        </div>

        <div style="margin-bottom: 1.5rem;">
          <label for="input-email" style="display: block; font-size: 0.82rem; font-weight: 700; text-transform: uppercase; letter-spacing: 0.05em; color: var(--silver); margin-bottom: 0.5rem;">
            Purchase Email
          </label>
          <input
            id="input-email"
            type="email"
            placeholder="e.g. you@example.com (optional for legacy keys)"
            style="width: 100%; padding: 0.85rem 1rem; border-radius: 10px; background: var(--bg); border: 1.5px solid var(--border); color: var(--white); font-size: 0.95rem; outline: none; transition: border-color 0.2s;"
            onfocus="this.style.borderColor='var(--emerald)'"
            onblur="this.style.borderColor='var(--border)'"
          />
          <span style="display: block; font-size: 0.8rem; color: var(--silver); margin-top: 0.4rem;">
            The email where you received your Gumroad purchase receipt.
          </span>
        </div>

        <button
          id="btn-login"
          type="submit"
          class="btn btn-primary"
          style="width: 100%; padding: 0.85rem 1.25rem; font-size: 1rem; font-weight: 700; border-radius: 10px; display: inline-flex; justify-content: center; align-items: center; gap: 0.5rem;"
        >
          <span>Access Device Manager</span>
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
            <line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/>
          </svg>
        </button>
      </form>
    </div>

    <!-- Dashboard View (When Authenticated) -->
    <div id="dashboard-section" style="display: none;">
      <!-- License Overview Card -->
      <div style="background: var(--card); border: 1px solid var(--border); border-radius: 18px; padding: 1.75rem 2rem; margin-bottom: 2rem; box-shadow: 0 8px 32px rgba(0,0,0,0.3);">
        <div style="display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 1rem; margin-bottom: 1.5rem; padding-bottom: 1.25rem; border-bottom: 1px solid var(--border);">
          <div>
            <div style="display: flex; align-items: center; gap: 0.6rem; margin-bottom: 0.35rem;">
              <span id="license-tier-badge" style="padding: 0.25rem 0.65rem; border-radius: 6px; font-size: 0.75rem; font-weight: 800; letter-spacing: 0.05em; background: var(--emerald-subtle); color: var(--emerald); border: 1px solid rgba(34, 197, 94, 0.3);">
                PRO ACTIVE
              </span>
              <span id="license-source-label" style="font-size: 0.8rem; color: var(--silver); font-weight: 500;">
                Gumroad Lifetime
              </span>
            </div>
            <div style="font-family: var(--font-mono); font-size: 1.05rem; font-weight: 700; color: var(--white);" id="license-key-masked">
              ····-····-····
            </div>
          </div>

          <div style="display: flex; align-items: center; gap: 1rem;">
            <div style="text-align: right;">
              <div style="font-size: 0.78rem; text-transform: uppercase; letter-spacing: 0.05em; color: var(--silver); font-weight: 700;">
                Active Slots
              </div>
              <div style="font-size: 1.4rem; font-weight: 800; color: var(--emerald);" id="device-count-gauge">
                0 / 3
              </div>
            </div>
            <button
              onclick="handleLogout()"
              class="btn"
              style="background: var(--card-elevated); color: var(--silver-light); border: 1px solid var(--border); padding: 0.55rem 1rem; border-radius: 8px; font-size: 0.85rem;"
            >
              Sign Out
            </button>
          </div>
        </div>

        <div style="display: flex; flex-wrap: wrap; gap: 1.5rem; font-size: 0.85rem; color: var(--silver);">
          <div><strong>Customer:</strong> <span id="customer-email-display" style="color: var(--white);">-</span></div>
          <div><strong>Max Devices:</strong> <span id="max-devices-display" style="color: var(--white);">3</span></div>
          <div><strong>Offline Grace:</strong> <span style="color: var(--cyan);">14 Days</span></div>
        </div>
      </div>

      <!-- Active Devices Section -->
      <div style="margin-bottom: 1rem; display: flex; align-items: center; justify-content: space-between;">
        <h2 style="font-size: 1.25rem; font-weight: 700; color: var(--white); display: flex; align-items: center; gap: 0.6rem;">
          <span>Registered Devices</span>
          <span id="devices-badge" style="font-size: 0.8rem; padding: 0.15rem 0.5rem; border-radius: 999px; background: var(--card-elevated); color: var(--silver-light); border: 1px solid var(--border);">
            0
          </span>
        </h2>
        <span style="font-size: 0.82rem; color: var(--silver);">
          Deactivating frees a slot instantly for another device.
        </span>
      </div>

      <!-- Privacy & Local-First Notice on Device Names -->
      <div style="background: rgba(56, 189, 248, 0.07); border: 1px solid rgba(56, 189, 248, 0.22); border-radius: 12px; padding: 0.85rem 1.15rem; margin-bottom: 1.5rem; display: flex; align-items: flex-start; gap: 0.75rem; font-size: 0.82rem; line-height: 1.5; color: var(--silver-light);">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="var(--cyan)" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" style="flex-shrink: 0; margin-top: 0.15rem;">
          <circle cx="12" cy="12" r="10"/>
          <line x1="12" y1="16" x2="12" y2="12"/>
          <line x1="12" y1="8" x2="12.01" y2="8"/>
        </svg>
        <div>
          <strong style="color: var(--white);">Note on Device Names:</strong>
          Closr is strictly local-first and never phones home when you edit settings or rename devices in the app. The names shown below reflect their initial activation names. If you recently renamed a device inside Closr, please verify the <strong>device type</strong>, <strong>hardware ID</strong>, and <strong>activation date</strong> when managing your slots.
        </div>
      </div>

      <!-- Devices Grid Container -->
      <div id="devices-list" style="display: flex; flex-direction: column; gap: 1rem;">
        <!-- Injected via JavaScript -->
      </div>

      <!-- Empty State -->
      <div id="devices-empty" style="display: none; background: var(--card); border: 1px dashed var(--border); border-radius: 16px; padding: 3rem 2rem; text-align: center;">
        <p style="color: var(--silver); font-size: 1rem; margin-bottom: 0.5rem;">
          No devices are currently registered under this license.
        </p>
        <span style="color: var(--silver-light); font-size: 0.85rem;">
          Open Closr on your Windows PC, Android phone, or tablet and activate your license key to register up to 3 devices.
        </span>
      </div>
    </div>

    <!-- Confirmation Modal Dialog -->
    <div id="confirm-modal" style="display: none; position: fixed; inset: 0; background: rgba(0,0,0,0.75); backdrop-filter: blur(6px); z-index: 1000; align-items: center; justify-content: center; padding: 1rem;">
      <div style="background: var(--card); border: 1.5px solid var(--border); border-radius: 18px; max-width: 440px; width: 100%; padding: 1.75rem; box-shadow: 0 16px 48px rgba(0,0,0,0.6);">
        <div style="display: flex; align-items: center; gap: 0.75rem; margin-bottom: 1rem;">
          <div style="width: 40px; height: 40px; border-radius: 10px; background: rgba(239, 68, 68, 0.15); border: 1px solid rgba(239, 68, 68, 0.3); display: flex; align-items: center; justify-content: center; color: #EF4444;">
            <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/>
              <line x1="12" y1="9" x2="12" y2="13"/>
              <line x1="12" y1="17" x2="12.01" y2="17"/>
            </svg>
          </div>
          <div>
            <h3 style="font-size: 1.15rem; font-weight: 700; color: var(--white);">Confirm Deactivation</h3>
            <span style="font-size: 0.8rem; color: var(--silver);">This action cannot be undone.</span>
          </div>
        </div>

        <p style="color: var(--silver-light); font-size: 0.9rem; line-height: 1.5; margin-bottom: 0.75rem;">
          Are you sure you want to deactivate <strong id="modal-device-name" style="color: var(--white);"></strong>?
          This device will drop back to Closr Free on its next validation, freeing a slot for another device immediately.
        </p>

        <p style="font-size: 0.8rem; color: var(--silver); background: var(--bg); border: 1px solid var(--border); border-radius: 8px; padding: 0.6rem 0.85rem; margin-bottom: 1.5rem; line-height: 1.45;">
          <strong>Tip:</strong> Device names reflect the name at activation time. If you renamed this device inside Closr later, it may appear here under its original name.
        </p>

        <div style="display: flex; justify-content: flex-end; gap: 0.75rem;">
          <button
            onclick="closeModal()"
            class="btn"
            style="background: var(--card-elevated); color: var(--silver-light); border: 1px solid var(--border); padding: 0.6rem 1.1rem; border-radius: 8px; font-size: 0.9rem;"
          >
            Cancel
          </button>
          <button
            id="modal-confirm-btn"
            onclick="confirmDeactivateAction()"
            class="btn"
            style="background: #EF4444; color: white; border: none; padding: 0.6rem 1.1rem; border-radius: 8px; font-size: 0.9rem; font-weight: 700;"
          >
            Deactivate Device
          </button>
        </div>
      </div>
    </div>
  </div>

  <script>
    let currentDevices = [];
    let pendingDeactivateFp = null;

    function showAlert(msg, isSuccess = false) {
      const banner = document.getElementById('portal-alert');
      const text = document.getElementById('portal-alert-msg');
      text.innerText = msg;
      banner.style.display = 'flex';
      if (isSuccess) {
        banner.style.background = 'rgba(34, 197, 94, 0.15)';
        banner.style.border = '1px solid rgba(34, 197, 94, 0.4)';
        banner.style.color = 'var(--emerald)';
      } else {
        banner.style.background = 'rgba(239, 68, 68, 0.15)';
        banner.style.border = '1px solid rgba(239, 68, 68, 0.4)';
        banner.style.color = '#EF4444';
      }
    }

    function dismissAlert() {
      document.getElementById('portal-alert').style.display = 'none';
    }

    function maskEmail(email) {
      if (!email || !email.includes('@')) return email || '-';
      const parts = email.split('@');
      const name = parts[0];
      const domain = parts[1];
      const maskedName = name.length <= 3 ? name[0] + '***' : name.slice(0, 3) + '***' + name.slice(-1);
      return maskedName + '@' + domain;
    }

    function getDeviceIconSvg(type) {
      const t = (type || 'laptop').toLowerCase();
      if (t === 'phone' || t === 'mobile') {
        return '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="5" y="2" width="14" height="20" rx="2" ry="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>';
      } else if (t === 'tablet') {
        return '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="2" width="16" height="20" rx="2" ry="2"/><line x1="12" y1="18" x2="12.01" y2="18"/></svg>';
      } else if (t === 'desktop') {
        return '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="2" y="3" width="20" height="14" rx="2" ry="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>';
      } else {
        return '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="12" rx="2" ry="2"/><line x1="2" y1="20" x2="22" y2="20"/></svg>';
      }
    }

    function formatDate(unixSecs) {
      if (!unixSecs) return 'Never';
      const d = new Date(unixSecs * 1000);
      return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
    }

    async function loadPortalDevices() {
      try {
        const resp = await fetch('/api/v1/portal/devices');
        if (resp.status === 401) {
          // Not logged in: show login view
          document.getElementById('login-section').style.display = 'block';
          document.getElementById('dashboard-section').style.display = 'none';
          return;
        }
        if (!resp.ok) {
          throw new Error('Failed to load device list');
        }
        const data = await resp.json();
        renderDashboard(data);
      } catch (err) {
        document.getElementById('login-section').style.display = 'block';
        document.getElementById('dashboard-section').style.display = 'none';
      }
    }

    function renderDashboard(data) {
      document.getElementById('login-section').style.display = 'none';
      document.getElementById('dashboard-section').style.display = 'block';

      const license = data.license || {};
      const devices = data.devices || [];
      currentDevices = devices;

      // Update License metadata
      const key = license.license_key || '';
      const maskedKey = key.length > 16 ? key.slice(0, 8) + '········' + key.slice(-8) : (key || 'PRO LICENSE');
      document.getElementById('license-key-masked').innerText = maskedKey;
      document.getElementById('customer-email-display').innerText = maskEmail(license.customer_email);
      document.getElementById('max-devices-display').innerText = license.max_devices || 3;
      document.getElementById('device-count-gauge').innerText = devices.length + ' / ' + (license.max_devices || 3);
      document.getElementById('devices-badge').innerText = devices.length;

      const sourceLabel = (license.source || 'gumroad').toUpperCase();
      document.getElementById('license-source-label').innerText = sourceLabel + ' LIFETIME';

      if (license.revoked) {
        const badge = document.getElementById('license-tier-badge');
        badge.innerText = 'REVOKED';
        badge.style.background = 'rgba(239, 68, 68, 0.15)';
        badge.style.color = '#EF4444';
        badge.style.borderColor = 'rgba(239, 68, 68, 0.4)';
        showAlert('This license has been refunded, disputed, or revoked. Active device slots have been disabled.', false);
      }

      // Render device cards
      const container = document.getElementById('devices-list');
      container.innerHTML = '';

      if (devices.length === 0) {
        document.getElementById('devices-empty').style.display = 'block';
        return;
      }
      document.getElementById('devices-empty').style.display = 'none';

      devices.forEach(dev => {
        const card = document.createElement('div');
        card.style.background = 'var(--card)';
        card.style.border = '1px solid var(--border)';
        card.style.borderRadius = '14px';
        card.style.padding = '1.25rem 1.5rem';
        card.style.display = 'flex';
        card.style.flexWrap = 'wrap';
        card.style.alignItems = 'center';
        card.style.justifyContent = 'space-between';
        card.style.gap = '1rem';

        const shortFp = (dev.device_fingerprint || '').slice(0, 8);
        const iconSvg = getDeviceIconSvg(dev.device_type);

        card.innerHTML = \`
          <div style="display: flex; align-items: center; gap: 1rem;">
            <div style="width: 44px; height: 44px; border-radius: 12px; background: var(--card-elevated); border: 1px solid var(--border); display: flex; align-items: center; justify-content: center; color: var(--emerald);">
              \${iconSvg}
            </div>
            <div>
              <div style="display: flex; align-items: center; gap: 0.5rem; margin-bottom: 0.25rem;">
                <span style="font-weight: 700; font-size: 1.05rem; color: var(--white); word-break: break-word;">
                  \${dev.device_name || 'Closr Device'}
                </span>
                <span style="font-size: 0.72rem; padding: 0.15rem 0.45rem; border-radius: 4px; background: var(--card-elevated); color: var(--silver); text-transform: uppercase; font-weight: 600;">
                  \${dev.device_type || 'laptop'}
                </span>
              </div>
              <div style="font-size: 0.8rem; color: var(--silver); display: flex; flex-wrap: wrap; gap: 0.75rem;">
                <span>ID: <code style="font-family: var(--font-mono); color: var(--silver-light);">\${shortFp}…</code></span>
                <span>•</span>
                <span>Activated: \${formatDate(dev.activated_at)}</span>
                <span>•</span>
                <span>Last seen: \${formatDate(dev.last_seen_at || dev.activated_at)}</span>
              </div>
            </div>
          </div>

          <button
            onclick="openDeactivateModal('\${dev.device_fingerprint}', '\${dev.device_name || "Closr Device"}')"
            class="btn"
            style="background: rgba(239, 68, 68, 0.1); color: #EF4444; border: 1px solid rgba(239, 68, 68, 0.25); padding: 0.5rem 0.9rem; border-radius: 8px; font-size: 0.82rem; font-weight: 600;"
            onmouseover="this.style.background='rgba(239, 68, 68, 0.2)'"
            onmouseout="this.style.background='rgba(239, 68, 68, 0.1)'"
          >
            Deactivate
          </button>
        \`;
        container.appendChild(card);
      });
    }

    async function handleLogin(event) {
      event.preventDefault();
      dismissAlert();

      const key = document.getElementById('input-license-key').value.trim();
      const email = document.getElementById('input-email').value.trim();
      const btn = document.getElementById('btn-login');

      if (!key) {
        showAlert('Please enter your Closr Pro license key.', false);
        return;
      }

      btn.disabled = true;
      btn.innerText = 'Verifying with Gumroad...';

      try {
        const resp = await fetch('/api/v1/portal/session', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ license_key: key, email: email }),
        });

        const data = await resp.json().catch(() => ({}));

        if (!resp.ok) {
          showAlert(data.error || 'Invalid license credentials or license revoked.', false);
          return;
        }

        showAlert('License verified successfully.', true);
        await loadPortalDevices();
      } catch (err) {
        showAlert('Network error connecting to license server. Please try again.', false);
      } finally {
        btn.disabled = false;
        btn.innerHTML = '<span>Access Device Manager</span><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><line x1="5" y1="12" x2="19" y2="12"/><polyline points="12 5 19 12 12 19"/></svg>';
      }
    }

    async function handleLogout() {
      try {
        await fetch('/api/v1/portal/logout', { method: 'POST' });
      } catch (_) {}
      document.getElementById('input-license-key').value = '';
      document.getElementById('input-email').value = '';
      document.getElementById('dashboard-section').style.display = 'none';
      document.getElementById('login-section').style.display = 'block';
      showAlert('You have been signed out.', true);
    }

    function openDeactivateModal(fp, name) {
      pendingDeactivateFp = fp;
      document.getElementById('modal-device-name').innerText = '"' + name + '"';
      document.getElementById('confirm-modal').style.display = 'flex';
    }

    function closeModal() {
      document.getElementById('confirm-modal').style.display = 'none';
      pendingDeactivateFp = null;
    }

    async function confirmDeactivateAction() {
      if (!pendingDeactivateFp) return;
      const fp = pendingDeactivateFp;
      closeModal();

      try {
        const resp = await fetch('/api/v1/portal/deactivate', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ device_fingerprint: fp }),
        });

        const data = await resp.json().catch(() => ({}));
        if (!resp.ok) {
          showAlert(data.error || 'Failed to deactivate device slot.', false);
          return;
        }

        showAlert('Device slot deactivated successfully. Slot is now free.', true);
        await loadPortalDevices();
      } catch (err) {
        showAlert('Network error during deactivation.', false);
      }
    }

    // Check existing session on boot
    window.addEventListener('DOMContentLoaded', () => {
      loadPortalDevices();
    });
  </script>
  `;
}
