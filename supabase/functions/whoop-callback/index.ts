// WHOOP ↔ Congruence: autorizar una vez y traer recuperación, sueño y esfuerzo cada hora.
//   ?check=1        qué falta (sin mostrar ningún valor)
//   ?start=<state>  empieza la autorización con un enlace de un solo uso (whoop_link.state)
//   ?code&state     vuelta de WHOOP: guarda los tokens y hace la primera lectura
//   ?sync=<clave>   lectura (la llama el cron; la clave es whoop_link.sync_key)
// Los datos quedan en user_data.stats_data.whoop, que la app conserva al subir sus pilares.
const SB_URL = Deno.env.get("SUPABASE_URL")!;
const SB_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
// Recortados: al pegarlos en el panel suele colarse un espacio o un salto de línea.
const CID = (Deno.env.get("WHOOP_CLIENT_ID") ?? "").trim();
const SEC = (Deno.env.get("WHOOP_CLIENT_SECRET") ?? "").trim();
const DUENO = "c4e734ed-ffce-41bb-befd-4b9092a7ad51";
const REDIRECT = `${SB_URL}/functions/v1/whoop-callback`;
const WHOOP = "https://api.prod.whoop.com";
const SCOPES = "read:recovery read:sleep read:cycles read:workout read:profile offline";

async function rest(path: string, init: RequestInit = {}) {
  const r = await fetch(`${SB_URL}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: SB_KEY, Authorization: `Bearer ${SB_KEY}`, "Content-Type": "application/json", ...(init.headers || {}) },
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`base de datos (${r.status}): ${t.slice(0, 200)}`);
  return t ? JSON.parse(t) : null;
}
const fila = async () => (await rest(`whoop_link?id=eq.${DUENO}&select=*`))?.[0] ?? null;
const guarda = (campos: Record<string, unknown>) =>
  rest(`whoop_link?id=eq.${DUENO}`, { method: "PATCH", body: JSON.stringify(campos) });
const pagina = (titulo: string, texto: string, status = 200) =>
  new Response(`<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${titulo}</title><body style="font:16px -apple-system,sans-serif;max-width:32rem;margin:18vh auto;padding:0 1.5rem;line-height:1.5"><h2>${titulo}</h2><p>${texto}</p>`,
    { status, headers: { "Content-Type": "text/html; charset=utf-8" } });
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

async function pideToken(campos: Record<string, string>) {
  const r = await fetch(`${WHOOP}/oauth/oauth2/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ ...campos, client_id: CID, client_secret: SEC }),
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`WHOOP no dio el token (${r.status}): ${t.slice(0, 200)}`);
  const d = JSON.parse(t);
  await guarda({
    access_token: d.access_token,
    ...(d.refresh_token ? { refresh_token: d.refresh_token } : {}),
    expires_at: new Date(Date.now() + (Number(d.expires_in) || 3600) * 1000).toISOString(),
  });
  return d.access_token as string;
}

async function token(): Promise<string> {
  const f = await fila();
  if (!f?.refresh_token) throw new Error("WHOOP no está autorizado todavía");
  if (f.access_token && f.expires_at && new Date(f.expires_at).getTime() > Date.now() + 120_000) return f.access_token;
  return pideToken({ grant_type: "refresh_token", refresh_token: f.refresh_token, scope: "offline" });
}

/** Una página (lo de cada hora) o, con `desde`, todas las páginas hasta esa fecha (la primera vez). */
async function lee(tk: string, ruta: string, desde?: string): Promise<any[]> {
  const out: any[] = [];
  let sigue = "";
  for (let p = 0; p < (desde ? 12 : 1); p++) {
    const u = new URL(`${WHOOP}/developer/v2/${ruta}`);
    u.searchParams.set("limit", "25");
    if (desde) u.searchParams.set("start", desde);
    if (sigue) u.searchParams.set("nextToken", sigue);
    const r = await fetch(u.toString(), { headers: { Authorization: `Bearer ${tk}` } });
    if (!r.ok) throw new Error(`WHOOP ${ruta} (${r.status}): ${(await r.text()).slice(0, 160)}`);
    const d = await r.json();
    out.push(...(d?.records ?? []));
    sigue = d?.next_token || "";
    if (!sigue) break;
  }
  return out;
}
const r1 = (n: unknown) => (typeof n === "number" && isFinite(n) ? Math.round(n * 10) / 10 : null);

async function sincroniza(diasAtras = 0) {
  const tk = await token();
  const desde = diasAtras > 0 ? new Date(Date.now() - diasAtras * 86_400_000).toISOString() : undefined;
  const [rec, sue, cic, ent] = await Promise.all([
    lee(tk, "recovery", desde), lee(tk, "activity/sleep", desde), lee(tk, "cycle", desde),
    // Los entrenamientos son un extra: si fallan, lo demás se guarda igual.
    lee(tk, "activity/workout", desde).catch(() => [] as any[]),
  ]);
  const filas = await rest(`user_data?id=eq.${DUENO}&select=stats_data,tz`);
  const tz = filas?.[0]?.tz || "Europe/Lisbon";
  const dia = (iso: string) => new Intl.DateTimeFormat("en-CA", { timeZone: tz }).format(new Date(iso));
  const stats = filas?.[0]?.stats_data ?? {};
  const dias: Record<string, any> = { ...(stats.whoop?.days ?? {}) };
  const pon = (k: string, campos: Record<string, unknown>) => { dias[k] = { ...(dias[k] ?? {}), ...campos }; };

  // El sueño cuenta para el día en que te despiertas; la recuperación va con ese sueño.
  const diaDeSueno: Record<string, string> = {};
  for (const s of sue) {
    if (s.nap || !s.end || s.score_state !== "SCORED") continue;
    const k = dia(s.end);
    diaDeSueno[String(s.id)] = k;
    const e = s.score?.stage_summary ?? {};
    const dormido = (e.total_in_bed_time_milli ?? 0) - (e.total_awake_time_milli ?? 0);
    pon(k, {
      sleepHours: r1(dormido / 3_600_000),
      sleepPerformance: r1(s.score?.sleep_performance_percentage),
      sleepEfficiency: r1(s.score?.sleep_efficiency_percentage),
      bedtime: s.start, wake: s.end,
    });
  }
  for (const r of rec) {
    if (r.score_state !== "SCORED") continue;
    const k = diaDeSueno[String(r.sleep_id)] ?? (r.created_at ? dia(r.created_at) : null);
    if (!k) continue;
    pon(k, { recovery: r1(r.score?.recovery_score), hrv: r1(r.score?.hrv_rmssd_milli), rhr: r1(r.score?.resting_heart_rate) });
  }
  for (const c of cic) {
    if (!c.start || c.score_state !== "SCORED") continue;
    pon(dia(c.start), { strain: r1(c.score?.strain) });
  }
  const porDia: Record<string, any[]> = {};
  for (const w of ent) {
    if (!w.start || !w.end) continue;
    (porDia[dia(w.start)] ??= []).push({
      sport: String(w.sport_name ?? w.sport_id ?? ""),
      minutes: r1((new Date(w.end).getTime() - new Date(w.start).getTime()) / 60_000),
      strain: r1(w.score?.strain),
    });
  }
  for (const k of Object.keys(porDia)) pon(k, { workouts: porDia[k] });
  const claves = Object.keys(dias).sort().slice(-120);
  stats.whoop = { updatedAt: new Date().toISOString(), days: Object.fromEntries(claves.map((k) => [k, dias[k]])) };
  await rest(`user_data?id=eq.${DUENO}`, { method: "PATCH", body: JSON.stringify({ stats_data: stats }) });
  await guarda({ last_sync: new Date().toISOString(), last_error: null });
  return claves.length;
}

Deno.serve(async (req) => {
  const q = new URL(req.url).searchParams;
  try {
    if (q.get("check")) {
      const f = await fila();
      return json({
        secrets: Object.keys(Deno.env.toObject()).filter((k) => /whoop/i.test(k)).sort(),
        autorizado: !!f?.refresh_token, ultima_lectura: f?.last_sync ?? null, ultimo_error: f?.last_error ?? null,
      });
    }
    if (q.get("sync")) {
      const f = await fila();
      if (!f || q.get("sync") !== f.sync_key) return json({ error: "clave inválida" }, 403);
      // ?dias=90 trae historia (se usa una vez); sin eso, lo reciente.
      const atras = Math.min(120, Math.max(0, Number(q.get("dias")) || 0));
      try { return json({ ok: true, dias: await sincroniza(atras) }); }
      catch (e) { await guarda({ last_error: String((e as Error).message).slice(0, 300) }); return json({ ok: false }, 502); }
    }
    if (!CID || !SEC) return pagina("Falta un paso", "Todavía no están los secretos WHOOP_CLIENT_ID y WHOOP_CLIENT_SECRET en Supabase.", 503);

    const f = await fila();
    const vale = (s: string | null) => !!s && !!f?.state && s === f.state && f.state_expires && new Date(f.state_expires).getTime() > Date.now();
    if (q.get("start")) {
      if (!vale(q.get("start"))) return pagina("Enlace vencido", "Este enlace ya se usó o caducó. Pide uno nuevo.", 403);
      const u = new URL(`${WHOOP}/oauth/oauth2/auth`);
      u.search = new URLSearchParams({ response_type: "code", client_id: CID, redirect_uri: REDIRECT, scope: SCOPES, state: f.state }).toString();
      return Response.redirect(u.toString(), 302);
    }
    if (q.get("error")) return pagina("WHOOP no autorizó", `WHOOP respondió: ${(q.get("error_description") || q.get("error") || "").slice(0, 200).replace(/[<>&]/g, "")}`, 400);
    if (q.get("code")) {
      if (!vale(q.get("state"))) return pagina("Enlace vencido", "La autorización no coincide con un enlace vigente. Pide uno nuevo.", 403);
      await pideToken({ grant_type: "authorization_code", code: q.get("code")!, redirect_uri: REDIRECT });
      await guarda({ state: null, state_expires: null });
      let dias = 0;
      try { dias = await sincroniza(90); } catch (e) { await guarda({ last_error: String((e as Error).message).slice(0, 300) }); }
      return pagina("WHOOP conectado", dias ? `Listo. Ya llegaron ${dias} días de datos a Congruence. Puedes cerrar esta pestaña.` : "Quedó autorizado, pero la primera lectura falló; se reintenta sola cada hora. Puedes cerrar esta pestaña.");
    }
    return pagina("WHOOP · Congruence", "Nada que hacer aquí.");
  } catch (e) {
    return pagina("Algo falló", String((e as Error).message).slice(0, 300).replace(/[<>&]/g, ""), 500);
  }
});
