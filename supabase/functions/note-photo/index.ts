// Guarda UNA foto que el teléfono tenía guardada, en su archivo y sin reemplazar ninguna. Recibe un formulario con `note` (la anotación, en JSON) y `photo`.
// Solo guarda el archivo. Después de `saved: true`, y también si contesta que la foto no se acepta, el teléfono manda la misma anotación, con el
// mismo id, por public.note_send: esa la aplica, o deja escrito por qué no y avisa.
// La llama la app con la sesión de quien la tomó, o sin sesión y con su llave del cuaderno (docs/disenos/la-puerta-del-cuaderno.md).
// verify_jwt apagado, como gate-link: con la app cerrada no hay sesión. La sesión o la llave las comprueba la base en public.note_photo_open,
// que se llama con la identidad de quien entrega. La llave de servicio solo escribe el archivo que la base contestó.
import { createClient } from "npm:@supabase/supabase-js@2.121.0";
import { type ErrorBase, guarda, lee, type Lugar, sesion } from "./foto.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
// El cajón más grande que usa el cuaderno admite 3 MB (visitor_docs), y la anotación 32 KB.
const MAYOR_ENVIO = 4 * 1024 * 1024;
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json(405, { message: "Método no permitido" });
  // Se corta mientras llega, antes de preguntarle nada a la base. El tope de cada archivo lo pone su cajón en Storage.
  let f: FormData | null;
  try { f = await lee(req, MAYOR_ENVIO); } catch { return json(503, { message: "la foto no llegó entera" }); }
  if (!f) return json(413, { code: "22023", message: "la foto pesa demasiado" });
  const foto = f.get("photo");
  let b: Record<string, unknown>;
  try { b = JSON.parse(String(f.get("note"))) ?? {}; } catch { b = {}; }
  if (!(foto instanceof File) || foto.size === 0) return json(400, { code: "22023", message: "falta la foto" });

  const url = Deno.env.get("SUPABASE_URL")!;
  const auth = { persistSession: false, autoRefreshToken: false };
  const quien = sesion(req);
  const suyo = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { auth, global: { headers: quien ? { Authorization: quien } : {} } });
  const servicio = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth });
  const r = await guarda(
    () => suyo.rpc("note_photo_open", {
      p_id: b.id, p_kind: b.kind, p_data: b.data, p_said: b.said, p_clock: b.clock ?? null, p_key: b.key ?? null, p_owner: b.owner ?? null,
    }) as PromiseLike<{ data: Lugar | null; error: ErrorBase | null }>,
    (bucket, path) => servicio.storage.from(bucket).upload(path, foto, { contentType: "image/jpeg", upsert: false }),
  );
  if (r.status === 503) console.error("note-photo: no se pudo guardar el archivo");
  return json(r.status, r.body);
});
