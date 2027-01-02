// Borra las fotos cuyo plazo de conservación venció (sites.photo_retention_days, 180 días por defecto):
// fotos de reporte de punto (salvo las ligadas a una novedad: keep = true), fotos del documento del visitante y
// fotos de ronda (patrol_settings.photo_retention_days, 30 días por defecto; el escaneo y su ubicación se conservan),
// y las de lo que un teléfono tenía guardado y no se pudo aplicar (90 días; docs/disenos/la-puerta-del-cuaderno.md).
// La despierta pg_cron una vez al día (private.photo_cleanup_tick). Supabase no deja borrar archivos
// desde SQL, por eso se hace aquí con la API de Storage. Qué borrar lo decide la base
// (photo_cleanup_batch); al terminar se marca con photo_cleanup_done (queda en audit_log).
// Pide el boleto de un solo uso de la base (x-push-ticket); sin él, 401. No recibe datos del llamador: cualquier llamada solo borra lo que ya venció.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const BATCH = 200;
const MAX_ROUNDS = 10;

type Row = { kind: "report" | "visitor_doc" | "patrol" | "note"; id: string; bucket: string; path: string };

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
  if (!(await boletoValido(db, req, "photo-cleanup"))) return json({ error: "no autorizado" }, 401);
  let deleted = 0;

  for (let i = 0; i < MAX_ROUNDS; i++) {
    const { data, error } = await db.rpc("photo_cleanup_batch", { p_limit: BATCH });
    if (error) return json({ ok: false, deleted, error: error.message }, 500);
    const rows = (data ?? []) as Row[];
    if (rows.length === 0) break;

    const reports: string[] = [];
    const entries: string[] = [];
    const patrols: string[] = [];
    const notes: string[] = [];
    for (const bucket of ["photo_reports", "visitor_docs", "patrol_photos", "incident_photos"]) {
      const mine = rows.filter((r) => r.bucket === bucket);
      if (mine.length === 0) continue;
      const { error: rmErr } = await db.storage.from(bucket).remove(mine.map((r) => r.path));
      if (rmErr) return json({ ok: false, deleted, error: rmErr.message }, 500);
      for (const r of mine) (r.kind === "note" ? notes : r.kind === "report" ? reports : r.kind === "patrol" ? patrols : entries).push(r.id);
    }
    const { error: doneErr } = await db.rpc("photo_cleanup_done", {
      p_reports: reports, p_entries: entries, p_patrols: patrols, p_notes: notes,
    });
    if (doneErr) return json({ ok: false, deleted, error: doneErr.message }, 500);
    deleted += rows.length;
    if (rows.length < BATCH) break;
  }
  return json({ ok: true, deleted });
});
