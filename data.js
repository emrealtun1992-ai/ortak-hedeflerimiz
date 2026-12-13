/* Veri katmanı: Supabase (ortak, grup kodlu) ya da bu telefonda yerel kayıt.
   Sayfanın geri kalanı küçük bir "db" arayüzü kullanır:
   db.collection(ad).onSnapshot(cb) / .doc(id).set|update|delete|onSnapshot */
(function () {
  const CFG = window.APP_CONFIG || {};
  const cloud = !!(CFG.supabaseUrl && CFG.supabaseKey && window.supabase);
  const LS = {
    get(k) { try { return JSON.parse(localStorage.getItem(k)); } catch (e) { return null; } },
    set(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (e) {} },
    del(k) { try { localStorage.removeItem(k); } catch (e) {} },
  };
  const ALPH = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const rid = (n = 16) => { const a = crypto.getRandomValues(new Uint8Array(n)); return Array.from(a, x => 'abcdefghijklmnopqrstuvwxyz0123456789'[x % 36]).join(''); };
  const clone = o => JSON.parse(JSON.stringify(o));
  const merge = (a, b) => { for (const k in b) { const v = b[k]; if (v && typeof v === 'object' && !Array.isArray(v) && a[k] && typeof a[k] === 'object' && !Array.isArray(a[k])) merge(a[k], v); else a[k] = clone(v); } return a; };

  let me = null, removed = false, sb = null, group = LS.get('rutin.group'), data = {}, synced = false, channel = null;
  const subs = new Set();
  const cacheKey = () => 'rutin.cache.' + (group ? group.id : 'x');
  const emit = () => { LS.set(cacheKey(), data); for (const f of subs) { try { f(); } catch (e) { console.error(e); } } };

  async function ensureAuth() {
    const { data: s } = await sb.auth.getSession();
    if (s && s.session) return s.session.user;
    const { data: r, error } = await sb.auth.signInAnonymously();
    if (error) throw error;
    return r.user;
  }
  async function fetchAll() {
    const rows = []; let from = 0;
    for (;;) {
      const { data: page, error } = await sb.from('items').select('col,id,data').eq('group_id', group.id).range(from, from + 999);
      if (error) throw error;
      rows.push(...page); if (page.length < 1000) break; from += 1000;
    }
    const d = {};
    for (const r of rows) (d[r.col] = d[r.col] || {})[r.id] = r.data;
    data = d; synced = true; emit();
  }
  function listen() {
    if (channel) sb.removeChannel(channel);
    channel = sb.channel('g-' + group.id)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'items', filter: 'group_id=eq.' + group.id }, p => {
        const row = p.eventType === 'DELETE' ? p.old : p.new;
        if (!row || !row.col) { fetchAll().catch(() => {}); return; }
        if (p.eventType === 'DELETE') { if (data[row.col]) delete data[row.col][row.id]; }
        else (data[row.col] = data[row.col] || {})[row.id] = row.data;
        emit();
      })
      .subscribe(st => { if (st === 'SUBSCRIBED') fetchAll().catch(() => {}); });
  }

  async function write(col, id, value) {
    const before = data[col] && data[col][id];
    if (value === null) { if (data[col]) delete data[col][id]; }
    else (data[col] = data[col] || {})[id] = clone(value);
    emit();
    if (!cloud) return;
    try {
      const q = value === null
        ? sb.from('items').delete().eq('group_id', group.id).eq('col', col).eq('id', id)
        : sb.from('items').upsert({ group_id: group.id, col, id, data: value, updated_at: new Date().toISOString() });
      const { error } = await q;
      if (error) throw error;
    } catch (e) {
      if (before === undefined) { if (data[col]) delete data[col][id]; } else (data[col] = data[col] || {})[id] = before;
      emit();
      throw { code: 'unavailable', message: String(e && e.message || e) };
    }
  }

  function snapOf(col, id) {
    const v = data[col] && data[col][id];
    return { id, exists: v !== undefined, data: () => (v === undefined ? undefined : clone(v)), metadata: { fromCache: !synced } };
  }
  function docRef(col, id) {
    id = id || rid();
    return {
      id,
      set: d => write(col, id, d),
      update: d => { const cur = data[col] && data[col][id]; if (cur === undefined) return Promise.reject({ code: 'invalid_argument' }); return write(col, id, merge(clone(cur), d)); },
      delete: () => write(col, id, null),
      onSnapshot(cb) { const f = () => cb(snapOf(col, id)); subs.add(f); setTimeout(f, 0); return () => subs.delete(f); },
    };
  }
  const db = {
    collection(col) {
      return {
        doc: id => docRef(col, id),
        onSnapshot(cb) {
          const f = () => cb({ docs: Object.keys(data[col] || {}).map(id => snapOf(col, id)), metadata: { fromCache: !synced } });
          subs.add(f); setTimeout(f, 0); return () => subs.delete(f);
        },
      };
    },
  };

  // ---- Ek gruplar: kişi ana grubunun dışında başka gruplara da girebilir (yalnızca ortak hedefler için) ----
  const ext = {}; const extSubs = new Set();
  const extEmit = () => { for (const f of extSubs) { try { f(); } catch (e) { console.error(e); } } };
  async function extFetch(gid) {
    const { data: rows, error } = await sb.from('items').select('col,id,data').eq('group_id', gid).in('col', ['goals', 'settings']);
    if (error) throw error; const d = {}; for (const r of rows) (d[r.col] = d[r.col] || {})[r.id] = r.data;
    if (ext[gid]) { ext[gid].data = d; LS.set('rutin.ext.' + gid, d); extEmit(); }
  }
  function extListen(gid) {
    const e = ext[gid]; if (!e || e.ch) return;
    e.ch = sb.channel('x-' + gid).on('postgres_changes', { event: '*', schema: 'public', table: 'items', filter: 'group_id=eq.' + gid }, () => extFetch(gid).catch(() => {})).subscribe();
  }
  async function extWrite(gid, col, id, value) {
    const e = ext[gid]; if (!e) throw { code: 'unavailable', message: 'grup yok' };
    const before = e.data[col] && e.data[col][id];
    if (value === null) { if (e.data[col]) delete e.data[col][id]; } else (e.data[col] = e.data[col] || {})[id] = clone(value);
    extEmit();
    const q = value === null ? sb.from('items').delete().eq('group_id', gid).eq('col', col).eq('id', id)
      : sb.from('items').upsert({ group_id: gid, col, id, data: value, updated_at: new Date().toISOString() });
    const { error } = await q;
    if (error) { if (before === undefined) { if (e.data[col]) delete e.data[col][id]; } else e.data[col][id] = before; extEmit(); throw { code: 'unavailable', message: String(error.message || error) }; }
  }
  async function refreshGroups() {
    if (!cloud || !sb || !group) return [];
    await ensureAuth();
    const { data: r, error } = await sb.rpc('my_groups'); if (error) throw error;
    const keep = new Set();
    for (const g of r || []) {
      if (g.id === group.id) continue; keep.add(g.id);
      if (!ext[g.id]) ext[g.id] = { g, data: LS.get('rutin.ext.' + g.id) || {}, ch: null }; else ext[g.id].g = g;
    }
    for (const id of Object.keys(ext)) if (!keep.has(id)) { try { if (ext[id].ch) sb.removeChannel(ext[id].ch); } catch (e) {} delete ext[id]; LS.del('rutin.ext.' + id); }
    extEmit();
    await Promise.all([...keep].map(id => extFetch(id).then(() => extListen(id)).catch(e => console.warn(e))));
    return r || [];
  }
  async function setExtName(gid, name) {
    const e = ext[gid]; if (!e || !name) return; const cur = (e.data.settings && e.data.settings.people) || {};
    if (cur[e.g.slot] === name) return; await extWrite(gid, 'settings', 'people', { ...cur, [e.g.slot]: name });
  }

  window.AppStore = {
    cloud,
    db,
    get group() { return group; },
    async init() {
      if (cloud) { const rec = !!window.__pwRecovery; // şifre yenileme bağlantısı: ayrı depoda açılır, bu cihazdaki mevcut hesap bozulmaz
        sb = window.supabase.createClient(CFG.supabaseUrl, CFG.supabaseKey, { auth: rec ? { persistSession: true, autoRefreshToken: false, storageKey: 'rutin-sifre-yenileme' } : { persistSession: true, autoRefreshToken: true } });
        sb.auth.onAuthStateChange((ev) => { if (ev === 'PASSWORD_RECOVERY') { window.__pwRecovery = true; window.dispatchEvent(new Event('pw-recovery')); } }); }
      if (cloud && window.__pwRecovery) return 'recovery';
      if (group && cloud && !group.code) { LS.del('rutin.group'); group = null; } // yerel denemeden kalan grup
      if (!group) return false;
      data = LS.get(cacheKey()) || {};
      if (!cloud) { synced = true; return true; }
      try {
        await ensureAuth();
        const { data: sl, error: se } = await sb.rpc('my_slot', { g: group.id });
        if (!se) {
          if (!sl) { removed = true; LS.del(cacheKey()); LS.del('rutin.group'); group = null; data = {}; return false; }
          me = sl; LS.set('rutin.me.' + group.id, sl);
        } else me = LS.get('rutin.me.' + group.id);
        listen(); await fetchAll();
      } catch (e) { me = LS.get('rutin.me.' + group.id); console.warn('Bağlantı yok, kayıtlı veri gösteriliyor', e); }
      document.addEventListener('visibilitychange', () => { if (!document.hidden && group) fetchAll().catch(() => {}); });
      window.addEventListener('online', () => { if (group) fetchAll().catch(() => {}); });
      return true;
    },
    async createGroup() {
      if (!cloud) { group = { id: rid(), code: '' }; LS.set('rutin.group', group); synced = true; return group; }
      await ensureAuth();
      const { data: r, error } = await sb.rpc('create_group');
      if (error) throw error;
      const row = Array.isArray(r) ? r[0] : r;
      group = { id: row.id, code: row.code }; LS.set('rutin.group', group); me = 'a'; LS.set('rutin.me.' + group.id, 'a');
      listen(); await fetchAll(); return group;
    },
    async joinGroup(code) {
      if (!cloud) throw new Error('local');
      await ensureAuth();
      const clean = String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
      const { data: r, error } = await sb.rpc('join_group', { p_code: clean });
      if (error) throw error;
      group = { id: r, code: clean }; LS.set('rutin.group', group);
      try { const { data: sl } = await sb.rpc('my_slot', { g: r }); me = sl || null; if (me) LS.set('rutin.me.' + r, me); } catch (e) {}
      listen(); await fetchAll(); return group;
    },
    async leaveGroup() {
      if (cloud && group) { try { await sb.rpc('leave_group', { p_group: group.id }); } catch (e) {} if (channel) sb.removeChannel(channel); }
      LS.del(cacheKey()); LS.del('rutin.group'); group = null; data = {};
    },
    codeAlphabet: ALPH,
    get me() { return me; },
    get removed() { return removed; },
    async members() { const { data: r, error } = await sb.rpc('list_members', { g: group.id }); if (error) throw error; return r || []; },
    async removeMember(uid) { const { error } = await sb.rpc('remove_member', { g: group.id, p_user: uid, p_delete_data: true }); if (error) throw error; await fetchAll(); },
    async newCode() { const { data: c, error } = await sb.rpc('new_group_code', { g: group.id }); if (error) throw error; group.code = c; LS.set('rutin.group', group); return c; },
    async weekStats(wk) { if (!cloud || !group) return null; const { data: r, error } = await sb.rpc('group_week_stats', { g: group.id, wk }); if (error) throw error; return r || []; },
    async vapidKey() { if (!cloud) return null; await ensureAuth(); const { data: k, error } = await sb.rpc('vapid_public_key'); if (error) throw error; return k || null; },
    async getSub(endpoint) { if (!cloud || !group) return null; const { data: r } = await sb.from('push_subs').select('*').eq('endpoint', endpoint).maybeSingle(); return r || null; },
    async saveSub(sub, prefs) {
      await ensureAuth();
      const row = { endpoint: sub.endpoint, group_id: group.id, sub, person: prefs.person || '', hour: prefs.hour, minute: prefs.minute || 0, week_day: prefs.week_day ?? 6, week_hour: prefs.week_hour ?? 21, week_minute: prefs.week_minute || 0, daily: !!prefs.daily, weekly: !!prefs.weekly, tz: Intl.DateTimeFormat().resolvedOptions().timeZone || 'Europe/Istanbul' };
      let { error } = await sb.from('push_subs').upsert(row);
      if (error && /minute|week_/.test(error.message || '')) { delete row.week_day; delete row.week_hour; delete row.week_minute; ({ error } = await sb.from('push_subs').upsert(row)); }
      if (error && /minute/.test(error.message || '')) { delete row.minute; ({ error } = await sb.from('push_subs').upsert(row)); }
      if (error) throw error;
    },
    async pokeInfo() { if (!cloud || !group) return []; const { data: r, error } = await sb.rpc('poke_info', { g: group.id }); if (error) throw error; return r || []; },
    async sendPoke(slot, m) { const { data: r, error } = await sb.rpc('send_poke', { g: group.id, target: slot, m: m || 0 }); if (error) throw error;
      if (r && r.has_push) sb.functions.invoke('send-reports', { body: { poke: r.id } }).catch(() => {}); return r; },
    async myPokes() { if (!cloud || !group) return []; const { data: r, error } = await sb.rpc('my_pokes'); if (error) throw error; return r || []; },
    async pokesSeen(ids) { if (!cloud || !ids.length) return; await sb.rpc('pokes_seen', { ids }); },
    async testPush() { if (!cloud) return null; await ensureAuth(); const { data: r, error } = await sb.functions.invoke('send-reports', { body: { test: true } }); if (error) throw error; return r; },
    // E-postayla hesap koruma (anonim hesaba e-posta eklenir; kimlik ve veriler aynı kalır)
    async account() { if (!cloud || !sb) return null; const { data: d } = await sb.auth.getUser(); const u = d && d.user; return u ? { email: u.email || '', pending: u.new_email || '', anon: !!u.is_anonymous } : null; },
    // E-posta + şifre: e-posta gönderilmez (Supabase'de "Confirm email" kapalı olmalı)
    async linkEmail(email, password) { await ensureAuth(); const { data: d, error } = await sb.auth.updateUser({ email, password }); if (error) throw error; const u = d && d.user; return { done: !!(u && u.email === email), pending: !!(u && u.new_email) }; },
    async sendReset(email) { const { error } = await sb.auth.resetPasswordForEmail(email, { redirectTo: location.origin + location.pathname }); if (error) throw error; },
    async setPassword(password) { const { error } = await sb.auth.updateUser({ password }); if (error) throw error; },
    async login(email, password) {
      const { error } = await sb.auth.signInWithPassword({ email, password }); if (error) throw error;
      const { data: r, error: e2 } = await sb.rpc('my_group'); if (e2) throw e2;
      const row = Array.isArray(r) ? r[0] : r; if (!row) return null;
      group = { id: row.id, code: row.code }; LS.set('rutin.group', group); me = row.slot || null; if (me) LS.set('rutin.me.' + group.id, me);
      removed = false; listen(); await fetchAll(); return group;
    },
    async logout() { try { if (channel) sb.removeChannel(channel); } catch (e) {} try { await sb.auth.signOut(); } catch (e) {} LS.del(cacheKey()); LS.del('rutin.group'); group = null; data = {}; me = null; },
    snapshot() { return clone(data); },
    refreshGroups,
    extGroups() { return Object.values(ext).map(e => ({ ...e.g, data: e.data })); },
    onExt(cb) { extSubs.add(cb); return () => extSubs.delete(cb); },
    extCol(gid, col) { return { doc: (id) => { id = id || rid(); return { id,
      set: d => extWrite(gid, col, id, d),
      update: d => { const e = ext[gid], cur = e && e.data[col] && e.data[col][id]; if (cur === undefined) return Promise.reject({ code: 'invalid_argument' }); return extWrite(gid, col, id, merge(clone(cur), d)); },
      delete: () => extWrite(gid, col, id, null) }; } }; },
    async createExtGroup(gname, myName) {
      await ensureAuth(); const { data: r, error } = await sb.rpc('create_group'); if (error) throw error;
      const row = Array.isArray(r) ? r[0] : r; await refreshGroups();
      await extWrite(row.id, 'settings', 'group', { name: gname || '' }).catch(() => {}); await setExtName(row.id, myName).catch(() => {}); return row;
    },
    async joinExtGroup(code, myName) {
      await ensureAuth(); const clean = String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
      const { data: gid, error } = await sb.rpc('join_group', { p_code: clean }); if (error) throw error;
      if (group && gid === group.id) return { same: true };
      await refreshGroups(); await setExtName(gid, myName).catch(() => {}); return { id: gid };
    },
    async leaveExtGroup(gid) { const { error } = await sb.rpc('leave_group', { p_group: gid }); if (error) throw error; await refreshGroups(); },
    async setGroupName(gid, gname) { if (group && gid === group.id) return db.collection('settings').doc('group').set({ name: gname }); return extWrite(gid, 'settings', 'group', { name: gname }); },

    async deleteAccount() {
      if (cloud && sb) { await ensureAuth(); const { error } = await sb.rpc('delete_my_account'); if (error) throw error;
        try { if (channel) sb.removeChannel(channel); } catch (e) {} try { await sb.auth.signOut({ scope: 'local' }); } catch (e) {} }
      try { Object.keys(localStorage).filter(k => /^rutin\.|^sb-/.test(k)).forEach(k => localStorage.removeItem(k)); } catch (e) {}
      group = null; data = {}; me = null;
    },
    async isAdmin() { if (!cloud || !sb) return false; const { data: r, error } = await sb.rpc('is_admin'); return !error && !!r; },
    async adminStats() { const { data: r, error } = await sb.rpc('admin_stats'); if (error) throw error; return r || {}; },
    async adminDelete(uid) { const { error } = await sb.rpc('admin_delete_user', { p_user: uid }); if (error) throw error; },
    async adminUsers() { const { data: r, error } = await sb.rpc('admin_users'); if (error) throw error; return r || []; },
    async removeSub(endpoint) { if (!cloud) return; await ensureAuth(); await sb.from('push_subs').delete().eq('endpoint', endpoint); },
  };
})();
