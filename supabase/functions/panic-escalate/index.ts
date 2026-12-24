// Pánico sin atender 90 s → llama por teléfono (Twilio) al supervisor del sitio y a los administradores
// activos de la empresa (nunca al súper admin ni a quien lo disparó). Repite cada 3 min, máximo 5 rondas.
// La despierta pg_cron (private.panic_escalate_tick). Secretos: TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_FROM.
// Sin ellos no hace nada (y no gasta rondas).
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const MAX_ROUNDS = 5;

// Guatemala: 8 dígitos → +502. Con código de país ya puesto, se respeta.
function e164(raw: string | null): string | null {
  if (!raw) return null;
  const plus = raw.trim().startsWith("+");
  const d = raw.replace(/\D/g, "");
  if (plus && d.length >= 8) return "+" + d;
  if (d.length === 8) return "+502" + d;
  if (d.length === 11 && d.startsWith("502")) return "+" + d;
  return null;
}

const esc = (s: string) => s.replace(/[<>&"']/g, " ");

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "método no permitido" }, 405);
  const sid = Deno.env.get("TWILIO_ACCOUNT_SID");
  const tok = Deno.env.get("TWILIO_AUTH_TOKEN");
  const from = Deno.env.get("TWILIO_FROM");
  if (!sid || !tok || !from) return json({ ok: false, reason: "llamadas sin configurar" });

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const now = Date.now();
  const iso = (ms: number) => new Date(ms).toISOString();

  const { data: pending } = await db.from("panic_events")
    .select("id, company_id, site_id, sender_id, sender_name, call_rounds, last_call_at")
    .is("attended_by", null)
    .lt("call_rounds", MAX_ROUNDS)
    .lt("created_at", iso(now - 90_000))
    .gt("created_at", iso(now - 30 * 60_000));

  let calls = 0;
  for (const ev of pending ?? []) {
    // Reclamar la ronda (si otra ejecución ya la tomó o alguien atendió, no se llama dos veces).
    let q = db.from("panic_events")
      .update({ last_call_at: iso(now), call_rounds: ev.call_rounds + 1 })
      .eq("id", ev.id).is("attended_by", null).eq("call_rounds", ev.call_rounds);
    q = ev.last_call_at ? q.lt("last_call_at", iso(now - 180_000)) : q.is("last_call_at", null);
    const { data: claimed } = await q.select("id").maybeSingle();
    if (!claimed) continue;
    const round = ev.call_rounds + 1;

    // SOS en ruta (supervisor o administrador): no hay sitio. Se llama a los supervisores de la empresa, no a los de un
    // sitio, igual que el aviso y el SMS (private.panic_audience y private.panic_sms_chain).
    const route = ev.site_id == null;
    const { data: site } = route
      ? { data: null }
      : await db.from("sites").select("name").eq("id", ev.site_id).maybeSingle();
    const { data: sups } = route
      ? await db.from("profiles").select("supervisor_id:id")
        .eq("role", "supervisor").eq("company_id", ev.company_id).eq("active", true)
      : await db.from("supervisor_sites").select("supervisor_id").eq("site_id", ev.site_id);
    const { data: admins } = await db.from("profiles").select("id")
      .eq("role", "company_admin").eq("company_id", ev.company_id).eq("active", true);
    const ids = new Set<string>([
      ...(sups ?? []).map((r: { supervisor_id: string }) => r.supervisor_id),
      ...(admins ?? []).map((r: { id: string }) => r.id),
    ]);
    ids.delete(ev.sender_id);
    if (ids.size === 0) continue;
    const { data: people } = await db.from("profiles").select("id, phone").in("id", [...ids]).eq("active", true);

    const msg = `Emergencia. Botón de pánico activado por ${esc(ev.sender_name ?? "un agente")}, ` +
      `${route ? "en ruta, fuera de un sitio" : `en ${esc(site?.name ?? "un sitio")}`}. Abra la aplicación SaaS DAG y toque Atendiendo.`;
    const twiml = `<Response><Say language="es-MX" voice="Polly.Mia" loop="3">${msg}</Say></Response>`;

    for (const p of people ?? []) {
      const to = e164(p.phone);
      if (!to) {
        await db.from("panic_calls").insert({
          event_id: ev.id, company_id: ev.company_id, user_id: p.id, round, ok: false, detail: "sin teléfono",
        });
        continue;
      }
      const res = await fetch(`https://api.twilio.com/2010-04-01/Accounts/${sid}/Calls.json`, {
        method: "POST",
        headers: {
          Authorization: "Basic " + btoa(`${sid}:${tok}`),
          "Content-Type": "application/x-www-form-urlencoded",
        },
        body: new URLSearchParams({ To: to, From: from, Twiml: twiml, Timeout: "40" }),
      });
      const body = await res.text();
      let detail = res.ok ? "llamada iniciada" : `error ${res.status}`;
      if (!res.ok) {
        try {
          detail += ": " + String(JSON.parse(body).message ?? "").slice(0, 120);
        } catch { /* sin detalle */ }
      }
      await db.from("panic_calls").insert({
        event_id: ev.id, company_id: ev.company_id, user_id: p.id, phone_last4: to.slice(-4), round,
        ok: res.ok, detail,
      });
      if (res.ok) calls++;
    }
  }
  return json({ ok: true, calls });
});
