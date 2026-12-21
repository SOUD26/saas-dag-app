// Envía la notificación de pánico (FCM) en dos olas (Isaac, 2026-11-27):
//   kind "panic"    → supervisores del sitio y monitoreo (los de turno; si nadie, todos los operadores). Sin supervisor con teléfono ni monitoreo de turno → también admins.
//                     Si la empresa exige monitoreo y nadie está de turno → también admins desde el primer segundo.
//   kind "escalate" → administradores, si nadie lo atendió en 2 min (lo llama pg_cron: private.panic_admin_tick).
//   kind "attended" → todos los que pudieron recibirlo, para callar la alarma. verify_jwt activo Y boleto de un solo uso de la base (x-push-ticket): sin boleto válido responde 401.
//   kind "closed"   → igual que "attended": el pánico se cerró, la sirena se apaga en todos los teléfonos (compañeros incluidos).
// COMPAÑEROS (Isaac, 2026-12-12): si el pánico lo activó un GUARDA, los demás guardas con puesto recibido en el MISMO sitio
//   (public.panic_peer_ids) reciben la misma alarma desde el primer segundo, en la ola 1, sin depender de que haya supervisor.
//   Llevan nombre y puesto del compañero, su última ubicación y el botón "Voy" (peer = "1"). "Voy" no frena la escalera.
// Envía solo lo necesario para la alarma: nombre de quien lo disparó, sitio y su teléfono (para LLAMAR). Las reglas de quién lo recibe viven aquí
// y en la base; el súper admin NO lo recibe (decisión de Isaac).
// Secreto necesario: FCM_SERVICE_ACCOUNT (el JSON de la cuenta de servicio de Firebase). Sin él, no hace nada.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

function b64url(input: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : new Uint8Array(input);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// Candado: la llamada tiene que traer el "boleto" de un solo uso que emitió la base (cabecera x-push-ticket) para ESTA
// función, este evento y este tipo. Se canjea con la llave de servicio; la llave pública sola ya no basta.
async function boletoValido(
  // deno-lint-ignore no-explicit-any
  db: any, req: Request, fn: string, eventId: string | null, kind: string,
): Promise<boolean> {
  const t = req.headers.get("x-push-ticket") ?? "";
  if (!/^[0-9a-f-]{36}$/i.test(t)) return false;
  const { data, error } = await db.rpc("push_ticket_use", { p_token: t, p_fn: fn, p_event: eventId, p_kind: kind });
  return !error && data === true;
}

async function accessToken(sa: { client_email: string; private_key: string }): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const unsigned = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" })) + "." + b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: unsigned + "." + b64url(sig),
    }),
  });
  const j = await res.json();
  if (!res.ok || !j.access_token) throw new Error("no se pudo autenticar con Firebase");
  return j.access_token as string;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "método no permitido" }, 405);
  let eventId = "";
  let kind = "panic";
  try {
    const b = await req.json();
    eventId = String(b.event_id ?? "");
    kind = b.kind === "attended" ? "attended" : b.kind === "closed" ? "closed" : b.kind === "escalate" ? "escalate" : "panic";
  } catch {
    return json({ error: "cuerpo inválido" }, 400);
  }
  if (!/^[0-9a-f-]{36}$/i.test(eventId)) return json({ error: "identificador inválido" }, 400);

  const raw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!raw) return json({ ok: false, reason: "FCM sin configurar" });
  let sa: { client_email: string; private_key: string; project_id: string };
  try {
    sa = JSON.parse(raw);
  } catch {
    return json({ ok: false, reason: "FCM_SERVICE_ACCOUNT no es un JSON válido" });
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  if (!(await boletoValido(db, req, "send-panic-push", eventId, kind))) return json({ error: "no autorizado" }, 401);

  type Ev = {
    id: string; company_id: string; site_id: string; sender_id: string; sender_name: string | null;
    sender_phone: string | null; attended_by: string | null; attended_name: string | null;
    escalated_at: string | null; post_id: string | null; lat: number | null; lng: number | null;
    happened_at: string | null; sender_role: string;
  };
  const cols = "id, company_id, site_id, sender_id, sender_name, sender_phone, attended_by, attended_name, escalated_at, post_id, lat, lng, happened_at, sender_role";
  let ev: Ev | null = null;
  if (kind === "panic") {
    // Se reclama una sola vez: si la función se llama dos veces, la segunda no envía nada.
    const { data } = await db.from("panic_events")
      .update({ push_sent_at: new Date().toISOString() })
      .eq("id", eventId).is("push_sent_at", null).select(cols).maybeSingle();
    ev = data as Ev | null;
    if (!ev) return json({ ok: true, sent: 0, reason: "ya enviado o no existe" });
  } else if (kind === "escalate") {
    // Sube a la administración una sola vez y solo si sigue sin atender.
    const { data } = await db.from("panic_events")
      .update({ escalated_at: new Date().toISOString() })
      .eq("id", eventId).is("escalated_at", null).is("attended_at", null).is("closed_at", null).select(cols).maybeSingle();
    ev = data as Ev | null;
    if (!ev) return json({ ok: true, sent: 0, reason: "ya escalado, atendido, cerrado o no existe" });
  } else if (kind === "closed") {
    const { data } = await db.from("panic_events").select(cols + ", closed_at").eq("id", eventId).maybeSingle();
    ev = data as Ev | null;
    if (!ev || !(data as { closed_at?: string | null } | null)?.closed_at) return json({ ok: true, sent: 0, reason: "no cerrado o no existe" });
  } else {
    const { data } = await db.from("panic_events").select(cols).eq("id", eventId).maybeSingle();
    ev = data as Ev | null;
    if (!ev || !ev.attended_by) return json({ ok: true, sent: 0, reason: "no atendido o no existe" });
  }

  const { data: site } = await db.from("sites").select("name").eq("id", ev.site_id).maybeSingle();
  const { data: sups } = await db.from("supervisor_sites").select("supervisor_id").eq("site_id", ev.site_id);
  const { data: admins } = await db
    .from("profiles").select("id").eq("role", "company_admin").eq("company_id", ev.company_id).eq("active", true);
  const supIds = (sups ?? []).map((r: { supervisor_id: string }) => r.supervisor_id);
  const adminIds = (admins ?? []).map((r: { id: string }) => r.id);
  // Monitoreo: los de turno; si nadie lo está, todos los operadores activos (nunca silencio).
  const { data: mons } = await db.rpc("panic_monitor_ids", { p_company: ev.company_id });
  const monRows = (mons ?? []) as { user_id: string; on_duty: boolean }[];
  const monAll = monRows.map((m) => m.user_id);
  const monOnDuty = monRows.filter((m) => m.on_duty).length;
  const { data: co } = await db.from("companies").select("monitoring_required").eq("id", ev.company_id).maybeSingle();
  const ids = new Set<string>();
  // Compañeros del sitio (solo si lo activó un guarda): los que tienen un puesto recibido en ese sitio, activos.
  // Para "closed" también los que ya dijeron "Voy" (aunque hayan entregado el puesto): su sirena se apaga igual.
  const peerSet = new Set<string>();
  if (ev.sender_role === "guard") {
    const { data: pe } = await db.rpc("panic_peer_ids", { p_event: ev.id });
    for (const r of (pe ?? []) as { user_id: string }[]) peerSet.add(r.user_id);
    if (kind === "closed" || kind === "attended") {
      const { data: rs } = await db.from("panic_responders").select("user_id").eq("event_id", ev.id);
      for (const r of (rs ?? []) as { user_id: string }[]) peerSet.add(r.user_id);
    }
    peerSet.delete(ev.sender_id);
  }
  if (kind === "panic") {
    // Primera ola: supervisores del sitio con teléfono registrado + monitoreo. Sin ninguno alcanzable, o si la
    // empresa exige monitoreo y nadie está de turno, la administración también desde el primer segundo.
    const { data: supTok } = supIds.length === 0 ? { data: [] } :
      await db.from("device_tokens").select("user_id").in("user_id", supIds).not("session_id", "is", null);
    const reachable = new Set((supTok ?? []).map((r: { user_id: string }) => r.user_id));
    reachable.delete(ev.sender_id);
    const noMonitor = co?.monitoring_required === true && monOnDuty === 0;
    if ((reachable.size > 0 || monOnDuty > 0) && !noMonitor) {
      for (const u of reachable) ids.add(u);
      for (const u of monAll) ids.add(u);
    } else {
      for (const u of [...supIds, ...adminIds, ...monAll]) ids.add(u);
      await db.from("panic_events").update({ escalated_at: new Date().toISOString() }).eq("id", ev.id).is("escalated_at", null);
    }
    for (const u of peerSet) ids.add(u); // los compañeros siempre suenan en la ola 1
  } else if (kind === "escalate") {
    for (const u of adminIds) ids.add(u);
  } else {
    const { data: allMon } = await db.from("profiles").select("id")
      .eq("role", "monitoreo").eq("company_id", ev.company_id).eq("active", true);
    // "closed" avisa a todos, administración incluida (callar una sirena no molesta); "attended" solo si ya escaló.
    const adminsToo = kind === "closed" || ev.escalated_at;
    for (const u of [...supIds, ...(allMon ?? []).map((r: { id: string }) => r.id), ...(adminsToo ? adminIds : []), ...peerSet]) ids.add(u);
  }
  ids.delete(ev.sender_id);
  if (kind === "attended" && ev.attended_by) ids.delete(ev.attended_by);
  if (ids.size === 0) return json({ ok: true, sent: 0, reason: "sin destinatarios" });

  // Hacer sonar o avisar: solo personas activas y solo fichas con sesión viva (un teléfono = un usuario).
  // Callar ("closed"): al revés, a TODA ficha de los destinatarios, aunque su sesión haya terminado o la cuenta se
  // haya desactivado después: una sirena que ya está sonando en ese teléfono tiene que apagarse igual. El mensaje
  // solo lleva el número del pánico, no datos de nadie.
  const silence = kind === "closed";
  let targetIds = [...ids];
  if (!silence) {
    const { data: active } = await db.from("profiles").select("id").in("id", targetIds).eq("active", true);
    targetIds = (active ?? []).map((r: { id: string }) => r.id);
    if (targetIds.length === 0) return json({ ok: true, sent: 0, reason: "sin destinatarios activos" });
  }
  let tq = db.from("device_tokens").select("id, token, user_id").in("user_id", targetIds);
  if (!silence) tq = tq.not("session_id", "is", null);
  const { data: tokens } = await tq;
  if (!tokens || tokens.length === 0) return json({ ok: true, sent: 0, reason: "sin teléfonos registrados" });

  let bearer: string;
  try {
    bearer = await accessToken(sa);
  } catch (e) {
    return json({ ok: false, reason: String((e as Error).message) });
  }

  // Mensaje SOLO DE DATOS y prioridad alta: lo recibe el servicio nativo de la app aunque esté cerrada
  // y arma la alarma que suena sin parar. (Con "notification" Android lo mostraría como aviso normal.)
  const base: Record<string, string> = kind === "closed"
    ? { type: "panic_closed", event_id: ev.id }
    : kind !== "attended"
    ? {
      type: "panic",
      event_id: ev.id,
      site_id: ev.site_id,
      sender_name: ev.sender_name ?? "Alguien",
      site_name: site?.name ?? "Sitio",
      sender_phone: ev.sender_phone ?? "",
    }
    : { type: "panic_attended", event_id: ev.id, attended_name: ev.attended_name ?? "Otra persona" };
  // Para los compañeros: puesto del que lo activó y su última ubicación (la del pánico o, si no hubo GPS, la del último latido).
  let peerExtra: Record<string, string> = {};
  if (kind === "panic" && peerSet.size > 0) {
    let postName = "";
    if (ev.post_id) {
      const { data: po } = await db.from("site_posts").select("name").eq("id", ev.post_id).maybeSingle();
      postName = po?.name ?? "";
    }
    let lat = ev.lat, lng = ev.lng, at = ev.happened_at;
    if (lat == null || lng == null) {
      const { data: gp } = await db.from("guard_presence").select("lat, lng, happened_at").eq("guard_id", ev.sender_id).maybeSingle();
      if (gp?.lat != null && gp?.lng != null) { lat = gp.lat; lng = gp.lng; at = gp.happened_at; }
    }
    peerExtra = {
      peer: "1",
      post_name: postName,
      lat: lat != null ? String(lat) : "",
      lng: lng != null ? String(lng) : "",
      pos_at: at ?? "",
    };
  }

  let sent = 0;
  const dead: string[] = [];
  await Promise.all(tokens.map(async (t: { id: string; token: string; user_id: string }) => {
    // Quien además es de otro rol (no pasa con guardas) recibiría la versión normal; el compañero, la suya.
    const data = kind === "panic" && peerSet.has(t.user_id) ? { ...base, ...peerExtra } : base;
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        message: { token: t.token, data, android: { priority: "HIGH", ttl: kind === "panic" || kind === "escalate" ? "900s" : "3600s" } },
      }),
    });
    if (res.ok) {
      sent++;
    } else {
      const body = await res.text();
      if (res.status === 404 || body.includes("UNREGISTERED")) dead.push(t.id);
    }
  }));
  if (dead.length > 0) await db.from("device_tokens").delete().in("id", dead);
  return json({ ok: true, kind, sent, removed: dead.length });
});
