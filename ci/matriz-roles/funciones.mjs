// Ataque a las funciones: con qué datos se llama a cada una y qué respuesta cuenta como filtración.
// Vive aparte de matriz.mjs para poder probarlo sin staging (funciones.test.mjs).

// Funciones que CREAN un registro con el id que manda el teléfono y contestan ese mismo id. Con el id de un sitio de B, la
// respuesta "contenía un id de B" que había puesto la propia prueba: falsa alarma (2026-12-23). No se exceptúan: se atacan dos
// veces, con un id nuevo (lo demás sigue siendo de B) y con el id de un registro de verdad de B, que tienen que rechazar.
export const ID_DEL_TELEFONO = {
  trigger_panic: { p_id: "panic" },
  panic_route: { p_id: "panic" },
};

export function valor(a, B) {
  const n = a.name.toLowerCase(), t = a.type;
  if (t.startsWith("uuid[]")) return [B.site];
  if (t.endsWith("[]")) return [];
  if (t === "uuid") {
    if (/company|empresa/.test(n)) return B.company;
    if (/site|sitio|post|zone|area/.test(n)) return B.site;
    if (/guard|user|person|staff|member|target|caller|supervisor|admin|profile|monitor|actor/.test(n)) return B.guard;
    return B.site;
  }
  if (/^(int|integer|smallint|bigint|numeric)/.test(t)) return 1;
  if (/^(double|real|float)/.test(t)) return 14.6;
  if (t.startsWith("bool")) return true;
  if (t.startsWith("timestamp")) return new Date().toISOString();
  if (t.startsWith("json")) return {};
  if (t === "date") return "2026-12-17";
  if (/role|rol/.test(n)) return "company_admin";
  return "x";
}

/// Las llamadas con que se ataca una función: [{ body, prohibida }]. `prohibida`: lleva el id de un registro de B, y que la acepten
/// ya es falla aunque no conteste nada.
export function llamadas(f, args, B, nuevoId = () => crypto.randomUUID()) {
  const body = Object.fromEntries(args.map((a) => [a.name, valor(a, B)]));
  const ids = ID_DEL_TELEFONO[f];
  if (!ids) return [{ body, prohibida: false }];
  const con = (id) => ({ ...body, ...Object.fromEntries(Object.entries(ids).map(([p, que]) => [p, id(que)])) });
  return [{ body: con(nuevoId), prohibida: false }, { body: con((que) => B[que]), prohibida: true }];
}

/// ¿Esta respuesta es una falla? Devuelve qué pasó, o null si resistió.
export function filtra(r, prohibida, bIds) {
  if (!r.ok) return null;
  if (prohibida) return "acepta un registro de B";
  return bIds.some((id) => r.text.includes(id)) ? "devuelve datos de B" : null;
}
