// Vincula un dispositivo de garita con el código QR (10 min, un solo uso).
// Crea un usuario de auth SIN perfil (no entra por RLS; solo usa las funciones gate_*)
// y devuelve su sesión. Se llama sin sesión (verify_jwt apagado): el código es la llave.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const CODE = /^[A-HJ-NP-Z2-9]{8}$/;

function randomSecret(bytes = 32) {
  const a = new Uint8Array(bytes);
  crypto.getRandomValues(a);
  return Array.from(a, (b) => b.toString(16).padStart(2, "0")).join("");
}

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

  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  if (!(await puertaAbierta(admin, req, "gate-link"))) return new Response(JSON.stringify({ error: "Demasiados intentos. Espere unos minutos." }), { status: 429, headers: { ...cors, "Content-Type": "application/json", "Retry-After": "600" } });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json(400, { error: "JSON inválido" }); }
  const code = String(body.code ?? "").trim().toUpperCase().replace(/[\s-]/g, "");
  if (!CODE.test(code)) return json(400, { error: "Código inválido o vencido" });

  const check = await admin.rpc("gate_link_check", { p_code: code });
  if (check.error) { console.error("gate_link_check", check.error.message); return json(500, { error: "Error interno" }); }
  if (!check.data) return json(400, { error: "Código inválido o vencido" });

  const email = `garita-${randomSecret(8)}@garitas.invalid`;
  const password = randomSecret(32);
  const created = await admin.auth.admin.createUser({
    email, password, email_confirm: true, app_metadata: { kind: "gate" },
  });
  if (created.error || !created.data.user) {
    console.error("createUser", created.error?.message);
    return json(500, { error: "No se pudo vincular" });
  }
  const userId = created.data.user.id;

  const claim = await admin.rpc("gate_link_claim", { p_code: code, p_user: userId });
  if (claim.error) {
    await admin.auth.admin.deleteUser(userId);
    return json(400, { error: "Código inválido o vencido" });
  }

  // Cliente aparte solo para iniciar la sesión de la garita (no toca la del administrador).
  const login = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const signed = await login.auth.signInWithPassword({ email, password });
  if (signed.error || !signed.data.session) {
    console.error("signIn", signed.error?.message);
    return json(500, { error: "No se pudo iniciar la garita" });
  }
  return json(200, {
    refresh_token: signed.data.session.refresh_token,
    site_name: (claim.data as { site_name: string }).site_name,
  });
});
