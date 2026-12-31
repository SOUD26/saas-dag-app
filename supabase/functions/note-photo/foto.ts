// Qué se le contesta a un teléfono que entrega una foto guardada (docs/disenos/la-puerta-del-cuaderno.md, "Las fotos").
// Quién puede y en qué archivo va lo decide la base (public.note_photo_open); aquí solo se guarda en ESE archivo, si está libre.
// No se le da al teléfono un enlace de subida: con ese mismo enlace Storage deja también leer el archivo durante 2 horas.
export type ErrorBase = { code?: string; message: string };
export type Lugar = { bucket?: string; path?: string; answer?: string; reason?: string; wait_s?: number };
export type ErrorArchivo = { message: string; statusCode?: string | number };

// La sesión de quien llama, si trae una. La llave pública de la app no es una sesión: sin ella se entra como visitante, con la llave del cuaderno.
export function sesion(req: Request): string | null {
  const v = req.headers.get("authorization") ?? "";
  return /^Bearer [\w-]+\.[\w-]+\.[\w-]+$/.test(v) ? v : null;
}

// Lee el envío contando lo que llega y lo corta al pasarse, diga lo que diga la cabecera (puede venir por trozos, sin decir cuánto pesa).
// Nulo: pesa demasiado.
export async function lee(req: Request, tope: number): Promise<FormData | null> {
  let n = 0;
  const medido = req.body?.pipeThrough(new TransformStream<Uint8Array, Uint8Array>({
    transform(trozo, c) {
      n += trozo.byteLength;
      if (n > tope) c.error(new Error("pesa demasiado")); else c.enqueue(trozo);
    },
  }));
  try {
    return await new Response(medido, { headers: { "content-type": req.headers.get("content-type") ?? "" } }).formData();
  } catch (e) {
    if (n > tope) return null;
    throw e;
  }
}

export async function guarda(
  abre: () => PromiseLike<{ data: Lugar | null; error: ErrorBase | null }>,
  pone: (bucket: string, path: string) => PromiseLike<{ error: ErrorArchivo | null }>,
): Promise<{ status: number; body: Record<string, unknown> }> {
  const { data, error } = await abre();
  // Lo que la base rechaza le llega al teléfono con su código, como si la hubiera llamado él: con esos códigos decide si insiste.
  if (error) return { status: 400, body: { code: error.code, message: error.message } };
  if (!data?.path || !data.bucket) return { status: 200, body: { ...data } };
  const { error: e } = await pone(data.bucket, data.path);
  const donde = { bucket: data.bucket, path: data.path };
  if (!e) return { status: 200, body: { ...donde, saved: true } };
  // Ya hay un archivo ahí: no se reemplaza. Para el teléfono la foto ya está.
  if (String(e.statusCode) === "409" || /already exists/i.test(e.message)) return { status: 200, body: { ...donde, saved: true } };
  // Ese archivo nunca va a entrar: muy grande o de otro tipo.
  if (["400", "413", "415"].includes(String(e.statusCode))) return { status: 400, body: { code: "22023", message: `la foto no se pudo guardar: ${e.message}` } };
  return { status: 503, body: { message: "no se pudo guardar la foto" } };
}
