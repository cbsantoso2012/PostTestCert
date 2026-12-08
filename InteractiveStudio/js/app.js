(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const page = document.body.dataset.page;
  const status = (message, kind = '') => { const el = $('status'); if (!el) return; el.hidden = false; el.textContent = message; el.className = 'notice' + (kind ? ' ' + kind : ''); };
  const gate = message => { const el = $('gate'); if (!el) return; el.textContent = message; const a = document.createElement('a'); a.href = 'index.html'; a.textContent = 'Kembali ke login'; el.append(a); };
  let client;
  try {
    const { url, key, storageKey } = window.IPS_CONFIG || {};
    if (!url || !key || !window.supabase) throw Error('Konfigurasi publik Supabase atau library belum tersedia. Pastikan folder ditempatkan di PostTestCert/InteractiveStudio dan koneksi internet aktif.');
    client = window.supabase.createClient(url, key, { auth: { storageKey, persistSession: true, autoRefreshToken: true, detectSessionInUrl: false } });
  } catch (e) { status(e.message, 'error'); gate(e.message); const b = $('login-button'); if (b) b.disabled = true; return; }
  async function presenter(user) {
    const { data, error } = await client.from('ips_presenters').select('user_id').eq('user_id', user.id).maybeSingle();
    if (error) throw Error('Akses IPS belum siap. Pastikan SQL Paket 1 sudah dipasang dan izin presenter tersedia.');
    if (!data) throw Error('Akun ini belum terdaftar sebagai presenter Interactive Studio.');
    return true;
  }
  async function logout() { const { error } = await client.auth.signOut({scope:'local'}); if(error) throw error; }
  if (page === 'login') {
    $('login-form').addEventListener('submit', async e => {
      e.preventDefault(); const button = $('login-button'); button.disabled = true; status('Memeriksa kredensial…');
      try {
        const { data, error } = await client.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});
        if(error || !data.user) throw Error('Login gagal. Periksa email, kata sandi, atau status konfirmasi akun.');
        try { await presenter(data.user); } catch(e) { await logout(); throw e; }
        location.replace('dashboard.html');
      } catch(e) { status(e.message || 'Login gagal.', 'error'); }
      finally { button.disabled = false; $('password').value = ''; }
    });
    return;
  }
  async function refresh() {
    const queries = [['ips_presentations','count-presentations'],['ips_sessions','count-sessions'],['ips_session_participants','count-participants'],['ips_quiz_answers','count-answers']];
    $('refresh').disabled = true; status('Memuat statistik…');
    try {
      const results = await Promise.all(queries.map(([table])=>client.from(table).select('id',{count:'exact',head:true})));
      results.forEach((r,i)=> { $(queries[i][1]).textContent=r.error || r.count===null ? '—' : new Intl.NumberFormat('id-ID').format(r.count); });
      if(results.some(r=>r.error)) throw Error('Sebagian statistik gagal dimuat. Periksa instalasi SQL dan akses presenter.');
      status('Terhubung ke Supabase. Statistik berhasil dimuat.', 'ok');
    } catch(e) { status(e.message,'error'); }
    finally { $('refresh').disabled = false; }
  }
  if (page === 'dashboard') {
    $('logout').addEventListener('click',async()=>{try{await logout();location.replace('index.html');}catch(e){status('Gagal keluar. Coba kembali.','error');}});
    $('refresh').addEventListener('click',refresh);
    (async()=>{try {
      const { data, error } = await client.auth.getUser();
      if(error || !data.user){location.replace('index.html');return;}
      await presenter(data.user);
      $('account-email').textContent=data.user.email || 'Presenter'; $('gate').hidden=true; $('workspace').hidden=false; await refresh();
    } catch(e){gate(e.message || 'Akses ditolak.');}})();
    client.auth.onAuthStateChange(event=>{ if(event==='SIGNED_OUT') location.replace('index.html'); });
  }
})();
