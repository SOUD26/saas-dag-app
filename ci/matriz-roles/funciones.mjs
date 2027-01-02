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

// Puertas que se abren SIN sesión con un boleto de un solo uso que solo la base crea (uuid al azar, 5 minutos, atado a un
// pánico). No es la llave del teléfono: quien llama es la propia base al confirmar el pánico (pg_net solo tiene la llave
// pública). Sin boleto bueno contestan `false` y no hacen nada (prueba R5 de supabase/tests/panico_en_dos_tiempos.sql);
// no leen ni devuelven ningún dato. Cualquier otra respuesta es una falla.
export const BOLETO_DE_UN_USO = new Set(["panic_finish_call"]);

/// Con qué se ataca una función que pide `p_ticket`: una llave inventada del tipo que la función espera (si no, la API la
/// rechaza por el formato y la función ni se prueba) y, en las de boleto, apuntando a un pánico de verdad de B.
export function llaveInventada(f, args, B, hex, uuid = () => crypto.randomUUID()) {
  return Object.fromEntries(args.map((a) => {
    if (a.name === "p_ticket") return [a.name, a.type === "uuid" ? uuid() : hex()];
    if (a.name === "p_id") return [a.name, uuid()];
    if (BOLETO_DE_UN_USO.has(f) && a.type === "uuid") return [a.name, B.panic];
    return [a.name, null];
  }));
}

/// ¿La función rechazó la llave inventada? Las de llave de teléfono: "no autorizado" (42501). Las de boleto: exactamente `false`.
export function rechazaLlave(f, r) {
  if (BOLETO_DE_UN_USO.has(f)) return r.ok === true && r.text.trim() === "false";
  return r.json?.code === "42501";
}

/// ¿La llamada vacía de un anónimo llegó a una función que no debía? (404 = firma no encontrada, no concluyente.)
export function abiertaSinPermiso(f, r, abiertasOk) {
  if (BOLETO_DE_UN_USO.has(f)) return !rechazaLlave(f, r);
  const llego = r.ok || (r.status >= 400 && ![401, 403, 404].includes(r.status) && r.json?.code !== "42501");
  return llego && !abiertasOk.has(f);
}

// ---------- qué cuenta como "probado" ----------
/// ¿La API no llegó a llamar la función? PGRST202: no existe con esos parámetros (en staging pasa con la función que un
/// PR estrena). PGRST203: hay dos variantes con los mismos nombres y la API no sabe cuál llamar. En los dos casos la
/// función NO se atacó: no es "resistió".
export const noEsta = (r) => (r.status === 404 && r.json?.code === "PGRST202") || r.json?.code === "PGRST203";

/// admin-users rechazó a quien SÍ entró con su sesión: solo vale un 403 ("no tiene permiso"). Un 401 dice que la
/// función no reconoció la sesión, así que la regla de permisos ni se llegó a probar; sin respuesta (0) o un 5xx es la
/// función caída. Ninguno de esos es "resistió" (en la base local salía 401 en todo y el chequeo quedaba verde).
export const rechazo = (r) => r.status === 403;

/// Algo que no se pudo probar, ¿queda como aviso (verde) o es falla? En la base propia del PR SIEMPRE es falla: ahí todo
/// lo del PR existe y nada tiene por qué quedar sin probar. En staging es aviso solo si quien llama dice que es esperable
/// (`esperable`: p. ej. la función es de un PR que aún no llegó al staging).
export const soloAviso = (local, esperable) => esperable && !local;

// ---------- la sesión del atacante tiene que entrar ----------
/// ¿La base, el almacenamiento o Auth rechazaron la SESIÓN (no el permiso)? Con la sesión vencida o mal puesta no se
/// llega a probar ninguna regla: eso no es "resistió". Un permiso negado a quien sí entró es 403 (o 42501), no esto.
export function sesionRechazada(r) {
  if (r.status === 401) return true;
  if (/^PGRST30[123]$/.test(r.json?.code ?? "")) return true;
  return r.status >= 400 && /jwt expired|invalid jwt|jwt malformed|invalid compact jws|jwserror|invalid signature/i.test(String(r.text ?? "").slice(0, 400));
}

/// Hace una llamada con la sesión del atacante. Si rechazan la sesión, la renueva y repite una vez; si la vuelven a
/// rechazar, lo anota (`anotar`) para que la fase salga "sin comprobar" y nunca "resistió".
export async function conSesion(a, pedir, renovar, anotar) {
  let r = await pedir(a.jwt);
  if (!sesionRechazada(r)) return r;
  await renovar(a);
  r = await pedir(a.jwt);
  if (sesionRechazada(r)) anotar(a, r);
  return r;
}

// ---------- catálogo leído del texto de las migraciones (modo staging) ----------
const ALIAS = { int: "integer", int4: "integer", int8: "bigint", bool: "boolean", float8: "double", float4: "real", timestamptz: "timestamp" };
const tipo = (t) => { const b = t.toLowerCase().replace(/^public\./, "").replace(/\[\]$/, ""); return (ALIAS[b] ?? b) + (/\[\]/.test(t) ? "[]" : ""); };
function trozos(lista) { // parte "a, b(c, d), e" por las comas de fuera
  const parts = []; let cur = "", dd = 0;
  for (const c of lista) {
    if (c === "(") dd++; if (c === ")") dd--;
    if (c === "," && dd === 0) { parts.push(cur); cur = ""; } else cur += c;
  }
  parts.push(cur);
  return parts.map((p) => p.trim()).filter(Boolean);
}
function entreParentesis(sql, i) { // texto desde i hasta el paréntesis que cierra
  let d = 1, j = i;
  while (d && j < sql.length) { d += (sql[j] === "(") - (sql[j] === ")"); j++; }
  return sql.slice(i, j - 1);
}

/// Las funciones de `public` que quedan después de todas las migraciones: [{ f, args: [{ name, type }] }], cada variante
/// (mismo nombre, otros tipos) por separado, como en la base. Una variante que una migración posterior borra
/// (`drop function`) no queda: la API contesta "no existe" y eso se leería como una función que falta en el staging
/// (pasó con unregister_device_token, borrada el 2026-12-21). Si el `drop` nombra tipos que no coinciden con ninguna
/// variante y hay más de una, no se borra ninguna: la que sobre saldrá como "no encontrada", a la vista, no callada.
/// En la base local no hace falta: el catálogo sale de la base (catalogo.sql).
export function funcionesDelTexto(sql) {
  const variantes = new Map(); // nombre -> Map(firma de tipos -> args)
  const pasos = [
    ...[...sql.matchAll(/create\s+(?:or\s+replace\s+)?function\s+public\.(\w+)\s*\(/gi)].map((m) => ({ m, crea: true })),
    ...[...sql.matchAll(/drop\s+function\s+(?:if\s+exists\s+)?public\.(\w+)\s*(\()?/gi)].map((m) => ({ m, crea: false })),
  ].sort((a, b) => a.m.index - b.m.index);
  for (const { m, crea } of pasos) {
    const f = m[1], dentro = (crea || m[2]) ? trozos(entreParentesis(sql, m.index + m[0].length)) : null;
    if (!crea) {
      const v = variantes.get(f);
      if (!v) continue;
      if (!dentro) { variantes.delete(f); continue; }
      const firma = dentro.map((p) => { const w = p.split(/\s+/).filter((x) => !/^(in|out|inout|variadic)$/i.test(x)); return tipo(w[w.length > 1 && !/^(precision|with|without|time|zone|varying)$/i.test(w[1]) ? 1 : 0]); }).join(",");
      if (v.has(firma)) v.delete(firma); else if (v.size === 1) v.clear();
      if (!v.size) variantes.delete(f);
      continue;
    }
    const args = dentro.map((p) => {
      let w = p.split(/\s+/); if (/^(in|out|inout|variadic)$/i.test(w[0])) w = w.slice(1);
      const t = (w[1] || "text").toLowerCase();
      return { name: w[0].replace(/"/g, ""), type: t + (/\[\]/.test(p) && !t.endsWith("[]") ? "[]" : "") };
    });
    if (!variantes.has(f)) variantes.set(f, new Map());
    variantes.get(f).set(args.map((a) => tipo(a.type)).join(","), args);
  }
  return [...variantes].flatMap(([f, v]) => [...v.values()].map((args) => ({ f, args })));
}

/// Las carpetas de archivos (buckets) que crean las migraciones. La lista se escribía a mano en la matriz y se quedó
/// vieja: `patrol_photos` nunca se atacó (revisión del PR 227, F1).
export function bucketsDelTexto(sql) {
  const ids = new Set();
  for (const m of sql.matchAll(/insert\s+into\s+storage\.buckets\s*\(\s*id\b[^)]*\)\s*values\s*([\s\S]*?)(?:on\s+conflict|;)/gi))
    for (const fila of m[1].matchAll(/\(\s*'([^']+)'/g)) ids.add(fila[1]);
  return [...ids];
}
