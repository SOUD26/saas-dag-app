// Envía los avisos de la cola push_outbox (foto de punto, solicitud del cliente, relevo, alertas y, desde
// 2026-12-21, también el PÁNICO) por Firebase Cloud Messaging.
// Pánico: las filas kind "panic" / "panic_attended" / "panic_closed" salen con ese mismo `type`, que es el que
// el teléfono convierte en sirena, en "ya lo atienden" o en apagar la sirena. A quién le toca lo decide la base
// (private.panic_ring); aquí solo se envía, con los reintentos de la cola. La llaman un disparador al insertar ({id}) y la tarea de cada minuto para
// reintentar ({} = todo lo pendiente). verify_jwt activo Y boleto de un solo uso de la base (x-push-ticket): sin boleto válido responde 401.
// Mensaje SOLO DE DATOS con prioridad alta y type "notice" (o "wake" para despertar el latido del guarda, sin notificación): lo recibe el servicio nativo de la app
// (PanicMessagingService → GuardNotice) aunque la app esté cerrada o la pantalla bloqueada.
// Cada aviso se "reclama" antes de enviarse: dos llamadas a la vez no lo mandan dos veces.
// Secreto: FCM_SERVICE_ACCOUNT (el mismo del pánico). Sin él, no hace nada.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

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

// Tipos de la cola que el teléfono trata como pánico (ver PanicMessagingService.kt).
const PANIC_KINDS = new Set(["panic", "panic_attended", "panic_closed"]);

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

  // A qué fichas va cada aviso lo decide la base (push_outbox_tokens): aviso normal = cuenta activa y ficha con
  // sesión viva; despedida ("session_revoked") = fichas cuya sesión terminó, aunque la cuenta ya esté inactiva.
  const { data: tokens, error: tokErr } = await db.rpc("push_outbox_tokens", { p_ids: claimed.map((r) => r.id) });
  if (tokErr) {
    await db.from("push_outbox").update({ last_error: tokErr.message }).in("id", claimed.map((r) => r.id));
    return json({ ok: false, reason: tokErr.message }, 500);
  }
  type Tok = { outbox_id: string; token_id: string; token: string; farewell: boolean };

  let sent = 0;
  const dead = new Set<string>(); // fichas que Google dice que ya no existen: se borran siempre
  const farewellDone = new Set<string>(); // fichas sin sesión que ya entregaron su despedida
  for (const r of claimed) {
    const mine = ((tokens ?? []) as Tok[]).filter((t) => t.outbox_id === r.id);
    if (mine.length === 0) {
      // Un pánico que se atendió mientras tanto ya quedó vencido con su motivo: no se le pisa.
      await db.from("push_outbox").update({ last_error: "sin teléfono registrado" }).eq("id", r.id)
        .gt("expires_at", new Date().toISOString());
      continue;
    }
    const ttl = Math.max(60, Math.floor((new Date(r.expires_at).getTime() - Date.now()) / 1000));
    // kind "wake" = despertar al guarda: mensaje de datos sin pantalla; la app solo manda un latido (no hay notificación).
    // Pánico: el `type` es el propio kind (sirena / atendido / cerrado). Lo demás es un aviso normal.
    // `notice_key`: los avisos repetidos de una misma alerta reemplazan al anterior en el teléfono en vez de apilarse.
    const noticeKey = typeof r.data?.notice_key === "string" && r.data.notice_key ? r.data.notice_key : r.dedupe_key;
    const data: Record<string, string> = {
      type: PANIC_KINDS.has(r.kind) ? r.kind : r.kind === "wake" ? "wake" : "notice",
      kind: r.kind,
      key: noticeKey,
      title: r.title,
      body: r.body,
    };
    for (const [k, v] of Object.entries(r.data ?? {})) {
      if (v !== null && v !== undefined && !(k in data)) data[k] = String(v);
    }
    let ok = 0;
    let lastErr = "";
    await Promise.all(mine.map(async (t) => {
      const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
        method: "POST",
        headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message: { token: t.token, data, android: { priority: "HIGH", ttl: `${ttl}s` } } }),
      });
      if (res.ok) {
        ok++;
        if (t.farewell) farewellDone.add(t.token_id);
      } else {
        const body = await res.text();
        lastErr = `FCM ${res.status}`;
        if (res.status === 404 || body.includes("UNREGISTERED")) dead.add(t.token_id);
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
  if (farewellDone.size > 0) {
    const { error: fErr } = await db.rpc("push_farewell_delivered", { p_token_ids: [...farewellDone] });
    if (fErr) console.error("push_farewell_delivered", fErr.message);
  }
  return json({ ok: true, sent, claimed: claimed.length, removed: dead.size + farewellDone.size });
});
