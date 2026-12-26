// Borra archivos sin dueño: su primera carpeta no es una empresa ni una persona que exista
// (por ejemplo, al borrar los datos demo). Qué borrar lo decide la base (storage_orphans_batch,
// solo service_role); Supabase no deja borrar archivos desde SQL. La despierta
// private.storage_orphans_tick(). Pide el boleto de un solo uso de la base (x-push-ticket); sin él, 401. No recibe datos del llamador.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

// Candado: la llamada tiene que traer el "boleto" de un solo uso que emitió la base (cabecera x-push-ticket) para ESTA
// función. Se canjea con la llave de servicio; la llave pública sola no basta (401).
async function boletoValido(
  // deno-lint-ignore no-explicit-any
  db: any, req: Request, fn: string,
): Promise<boolean> {
  const t = req.headers.get("x-push-ticket") ?? "";
  if (!/^[0-9a-f-]{36}$/i.test(t)) return false;
  const { data, error } = await db.rpc("push_ticket_use", { p_token: t, p_fn: fn, p_event: null, p_kind: "tick" });
  return !error && data === true;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "método no permitido" }, 405);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  if (!(await boletoValido(db, req, "storage-orphans"))) return json({ error: "no autorizado" }, 401);
  let deleted = 0;
  for (let i = 0; i < 10; i++) {
    const { data, error } = await db.rpc("storage_orphans_batch", { p_limit: 500 });
    if (error) return json({ ok: false, deleted, error: error.message }, 500);
    const rows = (data ?? []) as { bucket: string; path: string }[];
    if (rows.length === 0) break;
    for (const bucket of [...new Set(rows.map((r) => r.bucket))]) {
      const paths = rows.filter((r) => r.bucket === bucket).map((r) => r.path);
      const { error: rmErr } = await db.storage.from(bucket).remove(paths);
      if (rmErr) return json({ ok: false, deleted, error: rmErr.message }, 500);
      deleted += paths.length;
    }
    if (rows.length < 500) break;
  }
  return json({ ok: true, deleted });
});
