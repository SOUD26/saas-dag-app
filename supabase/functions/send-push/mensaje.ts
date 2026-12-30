// Arma el mensaje de datos que recibe el teléfono a partir de una fila de push_outbox. Aparte de index.ts para poder
// probarlo solo (mensaje_test.ts) y para que el emulador entregue exactamente el mismo mensaje que sale de verdad.

// Tipos de la cola que el teléfono trata como pánico (ver PanicMessagingService.kt).
const PANIC_KINDS = new Set(["panic", "panic_attended", "panic_closed"]);

export type Fila = {
  kind: string; title: string; body: string; dedupe_key: string; created_at: string;
  data: Record<string, unknown> | null;
};

export function mensaje(r: Fila): Record<string, string> {
  // kind "wake" = despertar al guarda: mensaje de datos sin pantalla; la app solo manda un latido (no hay notificación).
  // Pánico: el `type` es el propio kind (sirena / atendido / cerrado). Lo demás es un aviso normal.
  // `notice_key`: los avisos repetidos de una misma alerta reemplazan al anterior en el teléfono en vez de apilarse.
  // `queued_at`: cuándo escribió la base esta fila (en el cierre de un pánico, la hora en que se cerró). La hora de
  // Google no sirve: un reintento sale con hora nueva.
  const data: Record<string, string> = {
    type: PANIC_KINDS.has(r.kind) ? r.kind : r.kind === "wake" ? "wake" : "notice",
    kind: r.kind,
    key: typeof r.data?.notice_key === "string" && r.data.notice_key ? r.data.notice_key : r.dedupe_key,
    title: r.title,
    body: r.body,
    queued_at: r.created_at,
  };
  for (const [k, v] of Object.entries(r.data ?? {})) {
    if (v !== null && v !== undefined && !(k in data)) data[k] = String(v);
  }
  return data;
}
