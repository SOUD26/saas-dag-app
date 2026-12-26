// Canje del enlace de invitación de un condómino (alta solo por invitación, plan-condominos).
// Sin sesión: crea la cuenta con correo + contraseña. Con sesión de Google (sin perfil): liga esa cuenta.
// La validez del enlace, la casa y el perfil los decide SQL (redeem_member_invite, solo service_role).
// verify_jwt = false: el enlace de un solo uso (192 bits) es la credencial.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const TOKEN = /^[A-Za-z0-9_-]{20,64}$/;

// Freno de intentos (S8): la base cuenta por IP y por puerta; pasado el tope responde 429.
async function puertaAbierta(
  // deno-lint-ignore no-explicit-any
  admin: any, req: Request, door: string,
): Promise<boolean> {
  const ip = req.headers.get("cf-connecting-ip") ?? (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
  const { data, error } = await admin.rpc("door_attempt", { p_door: door, p_ip: ip });
  if (error) { console.error("door_attempt", error.message); return true; } // si falla el contador no se cierra la puerta a todos
  return data !== false;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { error: "Método no permitido" });

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  if (!(await puertaAbierta(admin, req, "resident-invite"))) return new Response(JSON.stringify({ error: "Demasiados intentos. Espere unos minutos." }), { status: 429, headers: { ...cors, "Content-Type": "application/json", "Retry-After": "600" } });
  let b: Record<string, unknown>;
  try { b = await req.json(); } catch { return json(400, { error: "Datos inválidos" }); }
  const token = String(b.token ?? "");
  if (!TOKEN.test(token)) return json(400, { error: "El enlace no es válido." });

  // ¿Viene con sesión (entró con Google)?
  const bearer = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  let sessionUser: { id: string; email?: string } | null = null;
  if (bearer && b.use_session === true) {
    const { data } = await admin.auth.getUser(bearer);
    if (data?.user) sessionUser = { id: data.user.id, email: data.user.email ?? undefined };
    if (!sessionUser) return json(401, { error: "Su sesión venció. Vuelva a entrar con Google." });
  }

  // Revisar el enlace antes de crear nada.
  const info = await admin.rpc("member_invite_info", { p_token: token });
  if (info.error) return json(500, { error: "Error interno" });
  const st = (info.data as { status?: string })?.status;
  if (st !== "ok") {
    const msg = st === "used" ? "Este enlace ya se usó." : st === "expired" ? "Este enlace venció. Pida uno nuevo a la administración."
      : "Este enlace ya no es válido. Pida uno nuevo a la administración.";
    return json(400, { error: msg });
  }

  let userId: string;
  let email: string;
  let created = false;
  if (sessionUser) {
    userId = sessionUser.id;
    email = String(sessionUser.email ?? "").toLowerCase();
    if (!EMAIL.test(email)) return json(400, { error: "Su cuenta de Google no tiene correo." });
  } else {
    email = String(b.email ?? "").trim().toLowerCase();
    const password = String(b.password ?? "");
    if (!EMAIL.test(email)) return json(400, { error: "Escriba un correo válido." });
    if (password.length < 8) return json(400, { error: "La contraseña debe tener al menos 8 caracteres." });
    const fullName = String((info.data as { full_name?: string })?.full_name ?? "");
    const c = await admin.auth.admin.createUser({
      email, password, email_confirm: true, user_metadata: { full_name: fullName },
    });
    if (c.error || !c.data?.user) {
      const msg = String(c.error?.message ?? "");
      if (/already|registered|exists/i.test(msg)) {
        return json(409, { error: "Ese correo ya tiene cuenta. Entre con ese correo y vuelva a abrir el enlace, o use otro correo." });
      }
      console.error("createUser", msg);
      return json(400, { error: "No se pudo crear la cuenta." });
    }
    userId = c.data.user.id;
    created = true;
  }

  const r = await admin.rpc("redeem_member_invite", { p_token: token, p_user: userId, p_email: email });
  if (r.error) {
    if (created) await admin.auth.admin.deleteUser(userId);
    const code = (r.error as { code?: string }).code;
    return json(code === "22023" ? 400 : 500, { error: code === "22023" ? r.error.message : "Error interno" });
  }
  return json(200, { ok: true, email, unit: (r.data as { unit?: string })?.unit ?? null });
});
