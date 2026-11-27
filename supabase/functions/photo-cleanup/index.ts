// Borra las fotos de reporte de punto con más de 30 días (salvo las ligadas a una novedad: keep = true).
// La despierta pg_cron una vez al día (private.photo_cleanup_tick). Supabase no deja borrar archivos
// desde SQL, por eso se hace aquí con la API de Storage. Idempotente: marca photo_deleted_at al borrar.
// No recibe datos del llamador: cualquier llamada solo borra lo que ya venció.
import { createClient } from "jsr:@supabase/supabase-js@2";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const BATCH = 100;
const MAX_BATCHES = 20;

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "método no permitido" }, 405);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const cutoff = new Date(Date.now() - 30 * 24 * 3600_000).toISOString();
  let deleted = 0;

  for (let i = 0; i < MAX_BATCHES; i++) {
    const { data: rows, error } = await db.from("photo_tasks")
      .select("id, photo_path")
      .not("photo_path", "is", null)
      .is("photo_deleted_at", null)
      .eq("keep", false)
      .lt("closed_at", cutoff)
      .order("closed_at")
      .limit(BATCH);
    if (error) return json({ ok: false, deleted, error: error.message }, 500);
    if (!rows || rows.length === 0) break;

    const paths = rows.map((r: { photo_path: string }) => r.photo_path);
    const { error: rmErr } = await db.storage.from("photo_reports").remove(paths);
    if (rmErr) return json({ ok: false, deleted, error: rmErr.message }, 500);

    const ids = rows.map((r: { id: string }) => r.id);
    const { error: upErr } = await db.from("photo_tasks")
      .update({ photo_deleted_at: new Date().toISOString() })
      .in("id", ids);
    if (upErr) return json({ ok: false, deleted, error: upErr.message }, 500);
    deleted += rows.length;
    if (rows.length < BATCH) break;
  }
  return json({ ok: true, deleted });
});
