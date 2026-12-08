/* Read the existing public configuration; do not change the old app or copy secrets. */
(() => {
  'use strict';
  const cfg = window.APP_CONFIG || {};
  const key = String(cfg.SUPABASE_KEY || '');
  let role = '';
  try { if (key.split('.').length === 3) role = JSON.parse(atob(key.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'))).role; } catch (_) { /* handled below */ }
  const allowed = key.startsWith('sb_publishable_') || role === 'anon';
  window.IPS_CONFIG = Object.freeze({ url: String(cfg.SUPABASE_URL || ''), key: allowed ? key : '', storageKey: 'ips-presenter-auth-v1' });
})();
