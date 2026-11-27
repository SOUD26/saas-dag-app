// Envía la notificación de pánico (FCM) al supervisor del sitio y a los administradores de la empresa.
// Lo llama un disparador de la base (pg_net) cuando entra un pánico. verify_jwt activo: se llama con la llave pública.
// No guarda ni envía ningún dato personal: solo "PÁNICO · nombre · sitio". Las reglas de quién lo recibe viven aquí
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
  try {
    eventId = String((await req.json()).event_id ?? "");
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

  // Se reclama una sola vez: si la función se llama dos veces, la segunda no envía nada.
  const { data: claimed } = await db
    .from("panic_events")
    .update({ push_sent_at: new Date().toISOString() })
    .eq("id", eventId)
    .is("push_sent_at", null)
    .select("id, company_id, site_id, sender_id, sender_name, attended_at")
    .maybeSingle();
  if (!claimed) return json({ ok: true, sent: 0, reason: "ya enviado o no existe" });

  const { data: site } = await db.from("sites").select("name").eq("id", claimed.site_id).maybeSingle();
  const { data: sups } = await db.from("supervisor_sites").select("supervisor_id").eq("site_id", claimed.site_id);
  const { data: admins } = await db
    .from("profiles").select("id").eq("role", "company_admin").eq("company_id", claimed.company_id).eq("active", true);
  const ids = new Set<string>([
    ...(sups ?? []).map((r: { supervisor_id: string }) => r.supervisor_id),
    ...(admins ?? []).map((r: { id: string }) => r.id),
  ]);
  ids.delete(claimed.sender_id);
  if (ids.size === 0) return json({ ok: true, sent: 0, reason: "sin destinatarios" });

  // Solo personas activas (un supervisor desactivado no recibe).
  const { data: active } = await db.from("profiles").select("id").in("id", [...ids]).eq("active", true);
  const activeIds = (active ?? []).map((r: { id: string }) => r.id);
  if (activeIds.length === 0) return json({ ok: true, sent: 0, reason: "sin destinatarios activos" });
  const { data: tokens } = await db.from("device_tokens").select("id, token").in("user_id", activeIds);
  if (!tokens || tokens.length === 0) return json({ ok: true, sent: 0, reason: "sin teléfonos registrados" });

  let bearer: string;
  try {
    bearer = await accessToken(sa);
  } catch (e) {
    return json({ ok: false, reason: String((e as Error).message) });
  }

  let sent = 0;
  const dead: string[] = [];
  await Promise.all(tokens.map(async (t: { id: string; token: string }) => {
    const res = await fetch(`https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`, {
      method: "POST",
      headers: { Authorization: `Bearer ${bearer}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        message: {
          token: t.token,
          notification: { title: "PÁNICO", body: `${claimed.sender_name} · ${site?.name ?? "sitio"}` },
          data: { type: "panic", event_id: claimed.id, site_id: claimed.site_id },
          android: {
            priority: "HIGH",
            ttl: "600s",
            notification: {
              channel_id: "panic_alarm",
              sound: "siren",
              notification_priority: "PRIORITY_MAX",
              visibility: "PUBLIC",
              default_vibrate_timings: true,
            },
          },
        },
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
  return json({ ok: true, sent, removed: dead.length });
});
