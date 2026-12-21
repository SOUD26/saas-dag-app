// Envía los avisos de trabajo de la cola push_outbox (foto de punto, solicitud del cliente, relevo) por
// Firebase Cloud Messaging. La llaman un disparador al insertar ({id}) y la tarea de cada minuto para
// reintentar ({} = todo lo pendiente). verify_jwt activo Y boleto de un solo uso de la base (x-push-ticket): sin boleto válido responde 401.
// Mensaje SOLO DE DATOS con prioridad alta y type "notice" (o "wake" para despertar el latido del guarda, sin notificación): lo recibe el servicio nativo de la app
// (PanicMessagingService → GuardNotice) aunque la app esté cerrada o la pantalla bloqueada.
// Cada aviso se "reclama" antes de enviarse: dos llamadas a la vez no lo mandan dos veces.
// Secreto: FCM_SERVICE_ACCOUNT (el mismo del pánico). Sin él, no hace nada.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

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

function b64url(input: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : new Uint8Array(input);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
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

type Row = {
  id: string; user_id: string; kind: string; title: string; body: string;
  data: Record<string, unknown>; dedupe_key: string; tries: number; expires_at: string;
};

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "método no permitido" }, 405);
  let only: string | null = null;
  try {
    const b = await req.json();
    if (b && typeof b.id === "string") only = b.id;
  } catch {
    // cuerpo vacío = todo lo pendiente
  }
  if (only !== null && !/^[0-9a-f-]{36}$/i.test(only)) return json({ error: "identificador inválido" }, 400);

  const raw = Deno.env.get("FCM_SERVICE_ACCOUNT");
  if (!raw) return json({ ok: false, reason: "FCM sin configurar" });
  let sa: { client_email: string; private_key: string; project_id: string };
  try {
    sa = JSON.parse(raw);
  } catch {
    return json({ ok: false, reason: "FCM_SERVICE_ACCOUNT no es un JSON válido" });
  }

  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  if (!(await boletoValido(db, req, "send-push", only, only ? "one" : "flush"))) return json({ error: "no autorizado" }, 401);
  const nowIso = new Date().toISOString();
  const staleIso = new Date(Date.now() - 50_000).toISOString();

  // Candidatos: el indicado, o todo lo pendiente que no venció.
  let q = db.from("push_outbox").select("id, tries")
    .is("sent_at", null).lt("tries", 3).gt("expires_at", nowIso);
  q = only ? q.eq("id", only) : q.order("created_at").limit(100);
  const { data: candidates, error } = await q;
  if (error) return json({ ok: false, reason: error.message }, 500);
  if (!candidates || candidates.length === 0) return json({ ok: true, sent: 0 });

  // Reclamar cada uno (si otra llamada lo tomó hace menos de 50 s, se salta).
  const claimed: Row[] = [];
  for (const c of candidates as { id: string; tries: number }[]) {
    const { data } = await db.from("push_outbox")
      .update({ claimed_at: nowIso, tries: c.tries + 1 })
      .eq("id", c.id).is("sent_at", null).eq("tries", c.tries)
      .or(`claimed_at.is.null,claimed_at.lt.${staleIso}`)
      .select("id, user_id, kind, title, body, data, dedupe_key, tries, expires_at")
      .maybeSingle();
    if (data) claimed.push(data as Row);
  }
  if (claimed.length === 0) return json({ ok: true, sent: 0, reason: "ya reclamados" });

  let bearer: string;
  try {
    bearer = await accessToken(sa);
  } catch (e) {
    const msg = String((e as Error).message);
    await db.from("push_outbox").update({ last_error: msg }).in("id", claimed.map((r) => r.id));
    return json({ ok: false, reason: msg });
  }

  const users = [...new Set(claimed.map((r) => r.user_id))];
  const { data: active } = await db.from("profiles").select("id").in("id", users).eq("active", true);
  const activeSet = new Set((active ?? []).map((r: { id: string }) => r.id));
  // Una ficha sin sesión (session_id null) ya no recibe avisos: su sesión terminó (cerró sesión, baja, clave
  // cambiada, el guarda entró en otro teléfono). Solo sirve para el aviso de despedida ("session_revoked").
  const { data: tokens } = await db.from("device_tokens").select("id, user_id, token, session_id")
    .in("user_id", [...activeSet]).eq("platform", "android");

  let sent = 0;
  const dead = new Set<string>();
  for (const r of claimed) {
    const farewell = r.kind === "session_revoked";
    const mine = (tokens ?? []).filter((t: { user_id: string; session_id: string | null }) =>
      t.user_id === r.user_id && (farewell || t.session_id !== null));
    if (!activeSet.has(r.user_id) || mine.length === 0) {
      await db.from("push_outbox").update({ last_error: "sin teléfono registrado" }).eq("id", r.id);
      continue;
    }
    const ttl = Math.max(60, Math.floor((new Date(r.expires_at).getTime() - Date.now()) / 1000));
    // kind "wake" = despertar al guarda: mensaje de datos sin pantalla; la app solo manda un latido (no hay notificación).
    const data: Record<string, string> = {
      type: r.kind === "wake" ? "wake" : "notice",
      kind: r.kind,
      key: r.dedupe_key,
      title: r.title,
      body: r.body,
    };
    for (const [k, v] of Object.entries(r.data ?? {})) {
      if (v !== null && v !== undefined && !(k in data)) data[k] = String(v);
    }
    let ok = 0;
    let lastErr = "";
    await Promise.all(mine.map(async (t: { id: string; token: string; session_id: string | null }) => {
      const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message: { token: t.token, data, android: { priority: "HIGH", ttl: `${ttl}s` } } }),
      });
      if (res.ok) {
        ok++;
        if (t.session_id === null) dead.add(t.id); // despedida entregada: la ficha sin sesión ya no sirve para nada
      } else {
        const body = await res.text();
        lastErr = `FCM ${res.status}`;
        if (res.status === 404 || body.includes("UNREGISTERED")) dead.add(t.id);
      }
    }));
    if (ok > 0) {
      sent++;
      await db.from("push_outbox").update({ sent_at: new Date().toISOString(), last_error: null }).eq("id", r.id);
    } else {
      await db.from("push_outbox").update({ last_error: lastErr || "no enviado" }).eq("id", r.id);
    }
  }
  if (dead.size > 0) await db.from("device_tokens").delete().in("id", [...dead]);
  return json({ ok: true, sent, claimed: claimed.length, removed: dead.size });
});
