// 5 dakikada bir çalışır: saati (saat:dakika) gelen telefonlara günlük (ve pazar günü haftalık) rapor bildirimi yollar.
// Ayar: verify_jwt = false. Çağrı, app_secrets'taki 'cron' değeriyle x-cron-secret başlığını taşımalı.
import { createClient } from "npm:@supabase/supabase-js@2.120.0";
import webpush from "npm:web-push@3.6.7";

const DAYS = ["Pazartesi", "Salı", "Çarşamba", "Perşembe", "Cuma", "Cumartesi", "Pazar"];
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

async function secret(name: string) {
  const { data } = await sb.from("app_secrets").select("value").eq("name", name).maybeSingle();
  return data?.value as string | undefined;
}
async function vapid() {
  let pub = await secret("vapid_public"), priv = await secret("vapid_private");
  if (!pub || !priv) {
    const k = webpush.generateVAPIDKeys();
    await sb.from("app_secrets").upsert([{ name: "vapid_public", value: k.publicKey }, { name: "vapid_private", value: k.privateKey }]);
    pub = k.publicKey; priv = k.privateKey;
  }
  webpush.setVapidDetails("https://github.com/emrealtun1992-ai/ortak-hedeflerimiz", pub, priv);
}

// Kullanıcının saat dilimindeki tarih bilgileri
function local(tz: string) {
  const f = new Intl.DateTimeFormat("en-CA", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23", weekday: "short" });
  const p = Object.fromEntries(f.formatToParts(new Date()).map((x) => [x.type, x.value]));
  const ymd = `${p.year}-${p.month}-${p.day}`;
  const wd = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].indexOf(p.weekday);
  const d = new Date(ymd + "T00:00:00Z"); d.setUTCDate(d.getUTCDate() - wd);
  return { ymd, hour: Number(p.hour), minute: Number(p.minute), dayIdx: wd, weekKey: d.toISOString().slice(0, 10), tz };
}

const prevWeek = (k: string) => { const d = new Date(k + "T00:00:00Z"); d.setUTCDate(d.getUTCDate() - 7); return d.toISOString().slice(0, 10); };
type Task = { name: string; day: number; mins?: number; who?: string; goal?: string; created?: number; done?: Record<string, unknown> };
const dur = (m: number) => { m = Math.round(m || 0); if (!m) return "0 dk"; const h = Math.floor(m / 60), r = m % 60; return h ? `${h} saat${r ? " " + r + " dk" : ""}` : `${r} dk`; };

function build(items: { col: string; id: string; data: any }[], person: string, L: ReturnType<typeof local>, weekly: boolean) {
  const tasks0: Task[] = items.filter((i) => i.col === "tasks").map((i) => ({ ...i.data, id: i.id }));
  const goals = items.filter((i) => i.col === "weekly").map((i) => ({ ...i.data, id: i.id }));
  const ppl = items.find((i) => i.col === "settings" && i.id === "people")?.data || {};
  const SL = ["a", "b", "c", "d", "e", "f", "h", "k"];
  let people = SL.filter((k) => ppl[k]); if (person && SL.includes(person) && !people.includes(person)) people.push(person); if (!people.length) people = ["_"];
  // Milat: görev eklendiği günden önceki günlerde sayılmaz
  const cfmt = new Intl.DateTimeFormat("en-CA", { timeZone: L.tz, year: "numeric", month: "2-digit", day: "2-digit" });
  const live = (t: Task) => { if (!t.created) return true; const d = new Date(L.weekKey + "T00:00:00Z"); d.setUTCDate(d.getUTCDate() + Number(t.day || 0)); return d.toISOString().slice(0, 10) >= cfmt.format(new Date(Number(t.created))); };
  const slots = (t: Task) => (SL.includes(t.who) && people.includes(t.who) ? [t.who] : people);
  const doneBy = (t: Task, p: string) => { const v: any = t.done?.[L.weekKey]; return v === true || !!(v && typeof v === "object" && v[p]); };
  const who = person && people.includes(person) ? [person] : people;
  const stat = (list: Task[]) => { let tot = 0, dn = 0, m = 0; const left: string[] = [];
    for (const t of list) for (const q of slots(t)) { if (!who.includes(q)) continue; tot++; if (doneBy(t, q)) { dn++; m += Number(t.mins) || 0; } else left.push(t.name); }
    return { tot, dn, m, left, p: tot ? Math.round((dn / tot) * 100) : 0 }; };
  const tasks = tasks0.filter(live);
  const name = who.length === 1 && who[0] !== "_" ? ppl[who[0]] : "";

  if (weekly) {
    const W = stat(tasks);
    if (!W.tot) return null;
    const gs = goals.map((g) => { const mine = tasks.filter((t) => t.goal === g.id && slots(t).some((q) => who.includes(q)));
      if (!mine.length) return null; const target = Math.max(1, Math.min(mine.length, Number(g.target) || mine.length));
      const dn = mine.filter((t) => slots(t).filter((q) => who.includes(q)).every((q) => doneBy(t, q))).length; return dn >= target; }).filter((x) => x !== null);
    const ok = gs.filter(Boolean).length;
    return { title: `Haftalık rapor${name ? " · " + name : ""}: %${W.p}`,
      body: `${W.dn}/${W.tot} görev, ${dur(W.m)}.${gs.length ? ` Hedefler: ${ok}/${gs.length} yakalandı.` : ""} ${W.p >= 80 ? "Harika gidiyor!" : W.p >= 50 ? "İyi gidiyorsunuz, biraz daha!" : "Toparlamak için hâlâ vakit var."}` };
  }
  const D = stat(tasks.filter((t) => Number(t.day) === L.dayIdx));
  if (!D.tot) return null; // o gün görev yoksa bildirim gönderilmez
  return { title: `${DAYS[L.dayIdx]} raporu${name ? " · " + name : ""}: %${D.p}`,
    body: D.left.length ? `${D.dn}/${D.tot} görev yapıldı. Kalan: ${D.left.slice(0, 3).join(", ")}${D.left.length > 3 ? "…" : ""}` : `Bugünkü ${D.tot} görevin hepsi tamam, tebrikler! (${dur(D.m)})` };
}

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...CORS, "Content-Type": "application/json" } });

// Uygulamadaki "Test bildirimi gönder": giriş yapmış kullanıcının kendi telefonlarına hemen bir bildirim yollar.
async function testSend(req: Request) {
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = token ? await sb.auth.getUser(token) : { data: null };
  const uid = u?.user?.id;
  if (!uid) return json({ ok: false, error: "giris gerekli" }, 401);
  await vapid();
  const { data: subs } = await sb.from("push_subs").select("endpoint,sub").eq("user_id", uid);
  let sent = 0; const errors: string[] = [];
  for (const s of subs || []) {
    try { await webpush.sendNotification(s.sub, JSON.stringify({ title: "Test bildirimi", body: "Bildirimler çalışıyor 🎉", url: "./#rapor" }), { TTL: 600 }); sent++; }
    catch (e: any) { errors.push(String(e?.statusCode || e?.message || e)); if (e?.statusCode === 404 || e?.statusCode === 410) await sb.from("push_subs").delete().eq("endpoint", s.endpoint); }
  }
  return json({ ok: sent > 0, subs: (subs || []).length, sent, errors });
}

// 👋 Dürtme: send_poke RPC'siyle kaydedilen dürtmeyi, gönderen çağırınca alıcının telefonlarına yollar.
const POKE_MSG = ["Bugünkü rutinini unutma! 💪", "Hadi, birlikte yapalım! 🚀", "Harika gidiyorsun, devam! 👏"];
async function pokeSend(req: Request, id: number) {
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: u } = token ? await sb.auth.getUser(token) : { data: null };
  const uid = u?.user?.id;
  if (!uid) return json({ ok: false, error: "giris gerekli" }, 401);
  const { data: p } = await sb.from("pokes").select("*").eq("id", id).maybeSingle();
  if (!p || p.from_user !== uid) return json({ ok: false, error: "bulunamadi" }, 404);
  if (p.pushed || Date.now() - new Date(p.created_at).getTime() > 10 * 60 * 1000) return json({ ok: false, error: "zaten" });
  await sb.from("pokes").update({ pushed: true }).eq("id", id);
  const { data: m } = await sb.from("members").select("slot").eq("group_id", p.group_id).eq("user_id", uid).maybeSingle();
  const { data: ppl } = await sb.from("items").select("data").eq("group_id", p.group_id).eq("col", "settings").eq("id", "people").maybeSingle();
  const name = (m?.slot && (ppl?.data as any)?.[m.slot]) || "Bir arkadaşın";
  await vapid();
  const { data: subs } = await sb.from("push_subs").select("endpoint,sub").eq("user_id", p.to_user);
  let sent = 0;
  for (const s of subs || []) {
    try { await webpush.sendNotification(s.sub, JSON.stringify({ title: `👋 ${name} seni dürttü`, body: POKE_MSG[p.msg] || POKE_MSG[0], url: "./" }), { TTL: 6 * 3600, urgency: "high" }); sent++; }
    catch (e: any) { if (e?.statusCode === 404 || e?.statusCode === 410) await sb.from("push_subs").delete().eq("endpoint", s.endpoint); }
  }
  return json({ ok: true, sent });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const cron = await secret("cron");
  if (!cron || req.headers.get("x-cron-secret") !== cron) {
    const body = await req.json().catch(() => ({}));
    if (body?.test) return testSend(req);
    if (body?.poke) return pokeSend(req, Number(body.poke));
    return json({ ok: false, error: "forbidden" }, 403);
  }
  await vapid();
  const { data: subs } = await sb.from("push_subs").select("*");
  const { data: mem } = await sb.from("members").select("group_id,user_id");
  const isMember = (s: any) => !s.user_id || (mem || []).some((m: any) => m.group_id === s.group_id && m.user_id === s.user_id);
  const cache = new Map<string, any[]>();
  let sent = 0;
  for (const s of subs || []) {
    const L = local(s.tz || "Europe/Istanbul");
    // Saati geldiyse (en fazla 60 dk gecikmeyle) ve bugün gönderilmediyse
    const now = L.hour * 60 + L.minute;
    const lateD = now - (Number(s.hour) * 60 + (Number(s.minute) || 0));
    const dueD = s.daily && lateD >= 0 && lateD < 60 && s.last_sent !== L.ymd;
    const wd = s.week_day ?? 6, wh = s.week_hour ?? s.hour, wm = s.week_minute ?? (s.week_hour == null ? s.minute || 0 : 0);
    const lateW = now - (Number(wh) * 60 + (Number(wm) || 0));
    const dueW = s.weekly && L.dayIdx === Number(wd) && lateW >= 0 && lateW < 60 && s.last_week_sent !== L.ymd;
    if (!dueD && !dueW) continue;
    if (!isMember(s)) continue; // gruptan ayrılmış kişinin eski aboneliği
    if (!cache.has(s.group_id)) { const { data } = await sb.from("items").select("col,id,data").eq("group_id", s.group_id); cache.set(s.group_id, data || []); }
    const items = cache.get(s.group_id)!;
    // Görev yoksa (rapor boşsa) gönderilmiş sayılmaz: gün içinde görev eklenirse saat aralığında yine gider.
    const mD = dueD ? build(items, s.person, L, false) : null;
    // Pazartesi seçildiyse biten haftanın raporu, diğer günlerde bu haftanın durumu
    const mW = dueW ? build(items, s.person, Number(wd) === 0 ? { ...L, weekKey: prevWeek(L.weekKey) } : L, true) : null;
    for (const m of [mD, mW].filter(Boolean)) {
      try { await webpush.sendNotification(s.sub, JSON.stringify({ ...m, url: "./#rapor" }), { TTL: 6 * 3600, urgency: "high" }); sent++; }
      catch (e: any) { if (e?.statusCode === 404 || e?.statusCode === 410) await sb.from("push_subs").delete().eq("endpoint", s.endpoint); }
    }
    const upd: Record<string, string> = {};
    if (mD) upd.last_sent = L.ymd;
    if (mW) upd.last_week_sent = L.ymd;
    if (Object.keys(upd).length) await sb.from("push_subs").update(upd).eq("endpoint", s.endpoint);
  }
  return new Response(JSON.stringify({ ok: true, sent }), { headers: { "Content-Type": "application/json" } });
});
