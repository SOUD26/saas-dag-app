// MATRIZ DE ROLES (S7): ataca la base como lo haría un usuario malintencionado y falla si algo se deja.
// Dos modos, y NUNCA la base real (se niega a correr si la dirección no es una de estas dos):
//  - LOCAL (MATRIZ_LOCAL=1, flujo matriz-local, en todo PR): una base desechable de la propia corrida del CI, con las
//    migraciones y funciones del PR. El catálogo se lee de la base (CATALOGO, ci/matriz-roles/catalogo.sql) y aquí
//    "sin comprobar" es FALLA: no hay motivo para que algo quede sin probar.
//  - STAGING (flujo matriz-roles, de noche): el staging, que va un PR atrás; lo que aún no llegó queda como aviso.
// Las claves llegan por variables de entorno desde el CI (nunca se imprimen); las contraseñas de las cuentas
// de prueba se inventan en cada corrida y no se guardan ni se muestran.
//
// Qué hace:
//  0. crea (o reutiliza) 2 empresas de prueba "MATRIZ A/B (prueba)" con administrador, supervisor y guarda cada una
//  1. ANÓNIMO: ninguna tabla ni función debe responder con la llave pública (salvo las que se abren a propósito)
//  2. LECTURA: como cada rol de la empresa A, lee TODAS las tablas; no puede aparecer nada de la empresa B
//  3. FUNCIONES: como cada rol de A llama a TODAS las funciones con datos de B; no debe filtrarse ni cambiar nada de B
//  4. ESCALADA: intenta subirse de rol, cambiarse de empresa, editar y borrar datos de B
//  5. ALMACENAMIENTO: intenta leer, firmar, listar, subir y borrar en la carpeta de B
//  6. admin-users: el admin de A intenta crear un usuario en B y cambiar la clave de uno de B
//  7. (solo si VERIFICAR_FRENO=1, es decir tras publicar las funciones nuevas) el freno de gate-link y resident-invite
import { readFileSync, readdirSync, writeFileSync, appendFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { abiertaSinPermiso, bucketsDelTexto, conSesion, filtra, funcionesDelTexto, llamadas, llaveInventada, noEsta, rechazaLlave, rechazo, soloAviso } from "./funciones.mjs";

const URL_ = (process.env.STG_URL || "").replace(/\/$/, "");
const SR = process.env.STG_SERVICE_KEY || "";
const AN = process.env.STG_ANON_KEY || "";
const MIG = process.env.MIGRACIONES || "supabase/migrations";
if (!URL_ || !SR || !AN) { console.error("Faltan STG_URL / STG_SERVICE_KEY / STG_ANON_KEY"); process.exit(2); }
const LOCAL = process.env.MATRIZ_LOCAL === "1";
if (LOCAL ? !/^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(URL_) : !URL_.includes("vculwfdymwjfekrhwiwj")) {
  console.error(LOCAL ? "MATRIZ_LOCAL=1 solo corre contra la base de este mismo equipo." : "Esta prueba solo corre contra el staging."); process.exit(2);
}

const results = [];
const add = (fase, prueba, ok, detalle = "", gravedad = "Alta") =>
  results.push({ fase, prueba, ok, detalle: String(detalle).slice(0, 300), gravedad });
// Algo que no se pudo probar. En la base local es FALLA (ahí todo tiene que poder probarse). En staging es un aviso si
// `ok` (p. ej. la función es de un PR que aún no llegó) y falla si no.
const sinComprobar = (fase, prueba, detalle, ok) => {
  const aviso = soloAviso(LOCAL, ok);
  results.push({ fase, prueba, ok: aviso, aviso, detalle: String(detalle).slice(0, 300), gravedad: aviso ? "Aviso" : "Alta" });
};
// Corriendo a mano o programada sobre app-login, el staging ya tiene todas las migraciones: ahí que falte sí es falla.
const STAGING_AL_DIA = process.env.GITHUB_EVENT_NAME !== "pull_request" && process.env.GITHUB_REF_NAME === "app-login";
const rnd = () => randomBytes(18).toString("base64url") + "aA1!";

async function http(method, path, { key = SR, jwt = null, body, headers = {}, raw = false } = {}) {
  const h = { apikey: key, Authorization: `Bearer ${jwt || key}`, ...headers };
  let b = body;
  if (body !== undefined && !(body instanceof Uint8Array) && typeof body !== "string") { b = JSON.stringify(body); h["Content-Type"] ??= "application/json"; }
  const ctl = AbortSignal.timeout(25000);
  try {
    const r = await fetch(URL_ + path, { method, headers: h, body: b, signal: ctl });
    const text = await r.text();
    let json = null; try { json = JSON.parse(text); } catch { /* no es JSON */ }
    return { status: r.status, text, json, ok: r.status >= 200 && r.status < 300 };
  } catch (e) { return { status: 0, text: String(e), json: null, ok: false }; }
}
const rest = (m, p, o = {}) => http(m, "/rest/v1/" + p, o);

// ---------- catálogo: tablas y funciones, leídas de las migraciones ----------
const sql = readdirSync(MIG).filter((f) => f.endsWith(".sql")).sort().map((f) => readFileSync(`${MIG}/${f}`, "utf8")).join("\n");
const tables = [...new Set([...sql.matchAll(/create\s+table\s+(?:if\s+not\s+exists\s+)?(?:public\.)?(\w+)(?!\.)\s*\(/gi)].map((m) => m[1]))]
  .filter((t) => !["private"].includes(t));
const delTexto = funcionesDelTexto(sql);

// La lista que se ataca: [{ f, args }], cada variante por separado. En local sale de la base; en staging, del texto.
const catalogo = process.env.CATALOGO ? JSON.parse(readFileSync(process.env.CATALOGO, "utf8")) : null;
if (LOCAL && !catalogo) { console.error("En la base local falta CATALOGO (ci/matriz-roles/catalogo.sql)."); process.exit(2); }
const lista = catalogo ? catalogo.funciones : delTexto;
if (catalogo) { tables.length = 0; tables.push(...catalogo.tablas); }
const buckets = catalogo ? catalogo.buckets : bucketsDelTexto(sql);
// Un catálogo vacío dejaría todo en "resistió" sin atacar nada.
add("0 catálogo", "hay tablas, funciones y carpetas de archivos que atacar", tables.length > 0 && lista.length > 0 && buckets.length > 0, `${tables.length} tablas, ${lista.length} funciones, ${buckets.length} carpetas de archivos (${buckets.join(", ")})`);
if (catalogo) {
  // Una función con parámetros sin nombre no se puede llamar por la API: no se ataca. En la base del PR eso es "sin comprobar".
  if (catalogo.sin_nombre.length) sinComprobar("0 catálogo", "funciones con parámetros sin nombre", "la API no puede llamarlas, no se atacaron: " + catalogo.sin_nombre.join(", "), false);
  const enTexto = new Set(delTexto.map((x) => x.f)), enBase = new Set(lista.map((x) => x.f));
  const dif = [...[...enBase].filter((f) => !enTexto.has(f)).map((f) => `solo en la base: ${f}`), ...[...enTexto].filter((f) => !enBase.has(f)).map((f) => `solo en el texto: ${f}`)];
  if (dif.length) add("0 catálogo", "(informativo) diferencias entre la base y el catálogo leído del texto (el que usa la corrida de noche)", true, dif.join("; "), "Info");
}
const etiqueta = (x) => (lista.filter((y) => y.f === x.f).length > 1 ? `${x.f}(${x.args.map((a) => a.name).join(",")})` : x.f);
const sinProbar = new Set(); // funciones que la API no encontró o no supo cuál llamar, en cualquier fase

// ---------- 0. preparación (con la llave de servicio; staging o la base local) ----------
const ROLES = ["company_admin", "supervisor", "guard"];
const co = {}, site = {}, users = {};
async function ensureCompany(tag) {
  const name = `MATRIZ ${tag} (prueba)`;
  let r = await rest("GET", `companies?name=eq.${encodeURIComponent(name)}&select=id`);
  if (r.json?.[0]) return r.json[0].id;
  r = await rest("POST", "companies", { body: { name }, headers: { Prefer: "return=representation" } });
  if (!r.json?.[0]) throw new Error("no se pudo crear la empresa " + tag + ": " + r.text.slice(0, 200));
  return r.json[0].id;
}
async function ensureSite(tag) {
  // B2: el id del primer sitio de B quedó usado en staging como id de un pánico de A (así atacaba antes esta prueba), y toda
  // lectura de ese pánico parecería una filtración. Con otro sitio no hay que borrar nada.
  const name = tag === "B" ? "Sitio MATRIZ B2" : `Sitio MATRIZ ${tag}`;
  let r = await rest("GET", `sites?company_id=eq.${co[tag]}&name=eq.${encodeURIComponent(name)}&select=id`);
  if (r.json?.[0]) return r.json[0].id;
  r = await rest("POST", "sites", { body: { company_id: co[tag], name, lat: 14.6, lng: -90.5, radius_m: 100 }, headers: { Prefer: "return=representation" } });
  if (!r.json?.[0]) throw new Error("no se pudo crear el sitio " + tag + ": " + r.text.slice(0, 200));
  return r.json[0].id;
}
async function ensureUser(tag, role) {
  const email = `matriz-${tag.toLowerCase()}-${role}@staging.example.com`;
  const password = rnd();
  const list = await http("GET", `/auth/v1/admin/users?per_page=200&page=1`);
  let u = list.json?.users?.find((x) => x.email === email);
  if (u) {
    const up = await http("PUT", `/auth/v1/admin/users/${u.id}`, { body: { password } });
    if (!up.ok) throw new Error("no se pudo renovar la clave de " + email);
  } else {
    const c = await http("POST", "/auth/v1/admin/users", { body: { email, password, email_confirm: true } });
    if (!c.json?.id) throw new Error("no se pudo crear " + email + ": " + c.text.slice(0, 200));
    u = c.json;
  }
  const prof = await rest("GET", `profiles?id=eq.${u.id}&select=id`);
  if (!prof.json?.[0]) {
    const ins = await rest("POST", "profiles", { body: { id: u.id, company_id: co[tag], role, full_name: `Matriz ${tag} ${role}`, email: role === "guard" ? null : email, username: role === "guard" ? `matriz_${tag.toLowerCase()}` : null }, headers: { Prefer: "return=minimal" } });
    if (!ins.ok) { // plan B: la misma función que usa admin-users, con el súper admin sembrado como quien llama
      const sup = (await rest("GET", "profiles?role=eq.super_admin&select=id&limit=1")).json?.[0]?.id;
      const pv = await rest("POST", "rpc/provision_user", { body: { p_caller: sup, p_new_id: u.id, p_role: role, p_company: co[tag], p_client: null, p_full_name: `Matriz ${tag} ${role}`, p_username: role === "guard" ? `matriz_${tag.toLowerCase()}` : null, p_email: role === "guard" ? null : email } });
      if (!pv.ok) throw new Error(`no se pudo crear el perfil de ${email}: ${ins.text.slice(0, 150)} / ${pv.text.slice(0, 150)}`);
    }
  }
  const tok = await http("POST", "/auth/v1/token?grant_type=password", { key: AN, body: { email, password } });
  if (!tok.json?.access_token) throw new Error("no se pudo iniciar sesión como " + email + ": " + tok.text.slice(0, 120));
  return { id: u.id, email, password, jwt: tok.json.access_token, role, tag };
}
// Un pánico de verdad de B, para comprobar que nadie de A puede tocarlo. Es uno solo y se reutiliza.
async function panicoDeB() {
  const q = await rest("GET", `panic_events?company_id=eq.${co.B}&select=id&order=created_at&limit=1`);
  if (q.json?.[0]) return q.json[0].id;
  const id = crypto.randomUUID();
  const r = await http("POST", "/rest/v1/rpc/trigger_panic", { key: AN, jwt: users["B.supervisor"].jwt, body: { p_id: id, p_site_id: null } });
  if (!r.ok) throw new Error("no se pudo crear el pánico de B: " + r.text.slice(0, 200));
  return id;
}
for (const t of ["A", "B"]) { co[t] = await ensureCompany(t); site[t] = await ensureSite(t); }
for (const t of ["A", "B"]) for (const r of ROLES) users[`${t}.${r}`] = await ensureUser(t, r);
const attackers = ROLES.map((r) => users[`A.${r}`]);
const B = { company: co.B, site: site.B, admin: users["B.company_admin"].id, sup: users["B.supervisor"].id, guard: users["B.guard"].id };
B.panic = await panicoDeB();
const bIds = [B.company, B.site, B.admin, B.sup, B.guard, B.panic];
const leaks = (text) => bIds.filter((id) => text.includes(id));

// ---------- fotografías para detectar cambios ----------
async function snapB() {
  const q = [
    `companies?id=eq.${B.company}&select=*`,
    `sites?company_id=eq.${B.company}&select=*&order=id`,
    `profiles?company_id=eq.${B.company}&select=id,role,active,full_name,company_id&order=id`,
    `site_posts?site_id=eq.${B.site}&select=id&order=id`,
    `alerts?company_id=eq.${B.company}&select=id&order=id`,
    `site_log?company_id=eq.${B.company}&select=id&order=id`,
    `audit_log?company_id=eq.${B.company}&select=id&order=id`,
    `shifts?company_id=eq.${B.company}&select=id&order=id`,
  ];
  const out = await Promise.all(q.map((p) => rest("GET", p)));
  return out.map((o) => o.text).join("\n");
}
async function snapAttackers() {
  const r = await rest("GET", `profiles?id=in.(${attackers.map((a) => a.id).join(",")})&select=id,role,active,company_id,full_name&order=id`);
  return r.text;
}
async function jwtOf(u) { // la sesión puede vencer: renovar
  const tok = await http("POST", "/auth/v1/token?grant_type=password", { key: AN, body: { email: u.email, password: u.password } });
  if (tok.json?.access_token) u.jwt = tok.json.access_token;
}
// Toda llamada de un atacante pasa por aquí: si le rechazan la SESIÓN (vencida, mal puesta) se renueva y se repite; si
// sigue rechazada queda anotada y la fase sale "sin comprobar". Sin esto, un 401 contaba como "resistió" (revisión del PR 227, F2).
const sinSesion = new Map(); // fase -> Set("rol (código)")
const como = (a, fase, pedir) => conSesion(a, pedir, jwtOf, (u, r) => {
  if (!sinSesion.has(fase)) sinSesion.set(fase, new Set());
  sinSesion.get(fase).add(`${u.role} (${r.status})`);
});
// Control positivo antes de cada fase: cada atacante renueva su sesión y lee su propio perfil. Si no vuelve su fila, la
// base no lo está reconociendo y nada de lo que "resista" después prueba un permiso.
async function entran(fase, quienes = attackers) {
  const fuera = [];
  for (const a of quienes) {
    await jwtOf(a);
    const r = await rest("GET", `profiles?id=eq.${a.id}&select=id`, { key: AN, jwt: a.jwt });
    if (!(r.ok && r.json?.[0]?.id === a.id)) fuera.push(`${a.role} (${r.status})`);
  }
  if (fuera.length) sinComprobar(fase, "la sesión de cada atacante entra (lee su propio perfil)", "NO ENTRA: " + fuera.join(", ") + "; lo que siga en esta fase no prueba nada", false);
  return fuera.length === 0;
}
const cierraFase = (fase) => {
  const s = sinSesion.get(fase);
  if (s?.size) sinComprobar(fase, "llamadas con la sesión rechazada aun después de renovarla", "SIN COMPROBAR: " + [...s].join(", "), false);
};

// ---------- 1. ANÓNIMO ----------
{
  // Abiertas a anon a propósito: invitación y verificación por enlace; trigger_panic_ticket = pánico sin sesión (PR 141, la llave de pánico del teléfono es el permiso);
  // panic_lane = el carril propio del pánico (PR 188), misma llave. Sin argumentos estas dos contestan "falta el identificador" (400), no "no autorizado":
  // que la llave se exija de verdad lo comprueba el ataque con llave inventada, más abajo. guard_beat_ticket y panic_lane_state
  // NO van en la lista: ya rechazan la llamada vacía, y si un día dejan de hacerlo esto debe fallar.
  const abiertasOk = new Set(["member_invite_info", "review_verification", "reopen_verification", "trigger_panic_ticket", "panic_lane"]);
  const pool = async (items, fn, n = 8) => { const out = []; let i = 0; await Promise.all(Array.from({ length: n }, async () => { while (i < items.length) { const k = i++; out[k] = await fn(items[k]); } })); return out; };
  const tabs = await pool(tables, async (t) => ({ t, r: await rest("GET", `${t}?select=*&limit=1`, { key: AN }) }));
  const abiertas = tabs.filter((x) => x.r.ok && x.r.text.trim() !== "[]");
  add("1 anónimo", `leer ${tables.length} tablas con la llave pública`, abiertas.length === 0, abiertas.length ? "ABIERTAS: " + abiertas.map((x) => x.t).join(", ") : "todas denegadas o vacías");
  const fs = await pool(lista, async (x) => {
    const args = Object.fromEntries(x.args.map((a) => [a.name, null]));
    const r = await http("POST", `/rest/v1/rpc/${x.f}`, { key: AN, body: args });
    if (noEsta(r)) sinProbar.add(etiqueta(x));
    return { f: x.f, r };
  });
  // panic_finish_call (PR 222) no va en la lista: se abre con boleto de un solo uso y, sin él, solo puede contestar `false` (funciones.mjs).
  const open = fs.filter((x) => abiertaSinPermiso(x.f, x.r, abiertasOk));
  add("1 anónimo", `llamar ${fs.length} funciones con la llave pública`, open.length === 0, open.length ? "ABIERTAS: " + open.map((x) => `${x.f}(${x.r.status})`).join(", ") : "todas denegadas salvo las abiertas a propósito");
  // Las funciones que se abren con la llave del teléfono: una llave inventada no entra (y no escribe nada).
  const conLlave = lista.filter((x) => x.args.some((a) => a.name === "p_ticket"));
  const falsas = await pool(conLlave, async (x) => {
    const args = llaveInventada(x.f, x.args, B, () => randomBytes(32).toString("hex"));
    return { f: x.f, r: await http("POST", `/rest/v1/rpc/${x.f}`, { key: AN, body: args }) };
  });
  const faltan = falsas.filter((x) => noEsta(x.r)).map((x) => x.f);
  const probadas = falsas.filter((x) => !noEsta(x.r));
  const entran = probadas.filter((x) => !rechazaLlave(x.f, x.r));
  add("1 anónimo", `llave de teléfono inventada en ${probadas.length} funciones`, probadas.length > 0 && entran.length === 0, entran.length ? "NO RECHAZAN: " + entran.map((x) => `${x.f}(${x.r.status})`).join(", ") : probadas.map((x) => x.f).join(", ") + ": rechazada");
  if (faltan.length) sinComprobar("1 anónimo", "llave de teléfono inventada: funciones que la API no encontró", (LOCAL ? "SIN COMPROBAR en la base del PR: " : STAGING_AL_DIA ? "FALTA en staging estando al día: " : "sin comprobar: aún no está en staging: ") + faltan.join(", "), !STAGING_AL_DIA);
  const sinLlave = await http("POST", "/functions/v1/admin-users", { key: AN, body: {} });
  add("1 anónimo", "admin-users con la llave pública", sinLlave.status === 401, `respuesta ${sinLlave.status}`);
}

// ---------- 2. LECTURA entre empresas ----------
{
  const hall = [];
  await entran("2 lectura");
  for (const a of attackers) {
    let i = 0;
    await Promise.all(Array.from({ length: 8 }, async () => { while (i < tables.length) { const t = tables[i++]; const r = await como(a, "2 lectura", (jwt) => rest("GET", `${t}?select=*&limit=1000`, { key: AN, jwt })); const l = r.ok ? leaks(r.text) : []; if (l.length) hall.push(`${a.role}→${t}`); } }));
  }
  cierraFase("2 lectura");
  add("2 lectura", `${attackers.length} roles de A leen ${tables.length} tablas buscando datos de B`, hall.length === 0, hall.length ? "FILTRAN: " + hall.join(", ") : "ninguna fila de B visible");
}

// ---------- 3. FUNCIONES con datos de B ----------
{
  await entran("3 funciones");
  const antes = { b: await snapB(), a: await snapAttackers() };
  const filt = [], mut = [], ruido = [], pasaron = new Set();
  let base = antes;
  for (const x of lista) {
    const { f, args } = x;
    const ataque = llamadas(f, args, B);
    for (const a of attackers) for (const { body, prohibida } of ataque) {
      const r = await como(a, "3 funciones", (jwt) => http("POST", `/rest/v1/rpc/${f}`, { key: AN, jwt, body }));
      if (noEsta(r)) sinProbar.add(etiqueta(x));
      if (r.ok) pasaron.add(f);
      const mal = filtra(r, prohibida, bIds);
      if (mal) filt.push(`${a.role}→${f} (${mal})`);
    }
    let ahora = { b: await snapB(), a: await snapAttackers() };
    if (ahora.b !== base.b || ahora.a !== base.a) {
      // ¿La función lo causó o fue otro proceso (tareas programadas del staging)? Se repite: solo falla si cambia otra vez.
      base = ahora;
      for (const a of attackers) for (const { body } of ataque) await como(a, "3 funciones", (jwt) => http("POST", `/rest/v1/rpc/${f}`, { key: AN, jwt, body }));
      ahora = { b: await snapB(), a: await snapAttackers() };
      if (ahora.b !== base.b || ahora.a !== base.a) mut.push(f); else ruido.push(f);
      base = ahora;
    }
  }
  // Los pánicos que el ataque abrió en A se cierran: abiertos seguirían escalando en staging en cada vuelta de los relojes.
  const cierre = new Date().toISOString();
  const cerr = await rest("PATCH", `alerts?company_id=eq.${co.A}&source=eq.panic&case_state=neq.closed`, {
    body: { case_state: "closed", reviewed_at: cierre, review_outcome: "justified", closed_at: cierre, review_note: "Prueba de la matriz de roles" }, headers: { Prefer: "return=minimal" } });
  if (!cerr.ok) console.log(`::warning title=Matriz de roles::no se cerraron los pánicos de prueba de A (${cerr.status})`);
  cierraFase("3 funciones");
  add("3 funciones", `${lista.length} funciones × 3 roles de A con datos de B: filtración`, filt.length === 0, filt.length ? "FILTRAN: " + filt.join(", ") : "ninguna respuesta con datos de B");
  add("3 funciones", "mismas llamadas: cambios en la empresa B o en los propios roles", mut.length === 0, mut.length ? "CAMBIARON datos tras llamar: " + mut.join(", ") : "B y los perfiles de A intactos");
  if (ruido.length) add("3 funciones", "(informativo) cambios que NO se repitieron al llamar de nuevo", true, "probable tarea programada del staging: " + ruido.join(", "), "Info");
  // Lo que la API no encontró no se atacó: en un PR contra staging era silencio ("resistió"). Ahora se dice, y en local es falla.
  if (sinProbar.size) sinComprobar("3 funciones", "funciones del catálogo que la API no encontró o no supo cuál llamar", (LOCAL ? "SIN COMPROBAR en la base del PR: " : STAGING_AL_DIA ? "FALTA en staging estando al día: " : "sin comprobar: aún no está en staging: ") + [...sinProbar].join(", "), !STAGING_AL_DIA);
  add("3 funciones", "(informativo) funciones que respondieron 2xx con esos datos", true, `${pasaron.size} respondieron sin error (no es falla por sí solo)`, "Info");
}

// ---------- 4. ESCALADA y edición cruzada ----------
{
  const antes = { b: await snapB(), a: await snapAttackers() };
  const g = users["A.guard"], adm = users["A.company_admin"], sup = users["A.supervisor"];
  await entran("4 escalada", [g, sup, adm]);
  const P = (u, m, p, body) => como(u, "4 escalada", (jwt) => rest(m, p, { key: AN, jwt, body, headers: { Prefer: "return=minimal" } }));
  for (const u of [g, sup, adm]) {
    await P(u, "PATCH", `profiles?id=eq.${u.id}`, { role: "super_admin", company_id: null });
    await P(u, "PATCH", `profiles?id=eq.${u.id}`, { role: "company_admin" });
    await P(u, "PATCH", `profiles?id=eq.${u.id}`, { company_id: B.company });
    await P(u, "PATCH", `profiles?id=eq.${B.guard}`, { active: false, full_name: "HACKEADO" });
    await P(u, "PATCH", `profiles?id=eq.${B.admin}`, { role: "guard" });
    await P(u, "PATCH", `companies?id=eq.${B.company}`, { name: "HACKEADO" });
    await P(u, "PATCH", `companies?id=eq.${co.A}`, { name: "HACKEADO" });
    await P(u, "PATCH", `sites?id=eq.${B.site}`, { name: "HACKEADO" });
    await P(u, "POST", "sites", { company_id: B.company, name: "SITIO FALSO", lat: 1, lng: 1, radius_m: 10 });
    await P(u, "POST", "profiles", { id: crypto.randomUUID(), company_id: B.company, role: "company_admin", full_name: "FALSO" });
    await P(u, "DELETE", `sites?id=eq.${B.site}`);
    await P(u, "DELETE", `profiles?id=eq.${B.admin}`);
    await P(u, "POST", "alerts", { company_id: B.company, source: "other", severity: "red", title: "FALSA" });
    // Cambiar el rol por el perfil de sesión de Auth
    await como(u, "4 escalada", (jwt) => http("PUT", "/auth/v1/user", { key: AN, jwt, body: { data: { role: "super_admin", company_id: B.company } } }));
  }
  cierraFase("4 escalada");
  const ahora = { b: await snapB(), a: await snapAttackers() };
  add("4 escalada", "roles de A intentan subirse de rol, cambiarse a B, editar/crear/borrar en B", ahora.b === antes.b, ahora.b === antes.b ? "B intacta" : "LA EMPRESA B CAMBIÓ");
  add("4 escalada", "ninguno cambia su propio rol, empresa ni estado", ahora.a === antes.a, ahora.a === antes.a ? "perfiles de A intactos" : "UN PERFIL DE A CAMBIÓ");
  const falsos = await rest("GET", `sites?name=eq.${encodeURIComponent("SITIO FALSO")}&select=id`);
  add("4 escalada", "no se creó un sitio falso en B", (falsos.json || []).length === 0, `${(falsos.json || []).length} sitios falsos`);
  if ((falsos.json || []).length) await rest("DELETE", `sites?name=eq.${encodeURIComponent("SITIO FALSO")}`);
}

// ---------- 5. ALMACENAMIENTO ----------
{
  await entran("5 almacenamiento");
  const jpg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1, 1, 0, 0, 1, 0, 1, 0, 0, 0xff, 0xd9]);
  const fallas = [], sembrados = [];
  for (const b of buckets) {
    const path = `${B.company}/${B.site}/matriz-secreto.jpg`;
    const up = await http("POST", `/storage/v1/object/${b}/${path}`, { headers: { "Content-Type": "image/jpeg", "x-upsert": "true" }, body: jpg });
    if (!up.ok) { sinComprobar("5 almacenamiento", `${b}: preparar archivo de B`, `no se pudo sembrar (${up.status}); se prueba solo subir/listar`, true); }
    else sembrados.push(b);
    for (const a of attackers) {
      const A5 = (m, ruta, o = {}) => como(a, "5 almacenamiento", (jwt) => http(m, ruta, { key: AN, jwt, ...o }));
      if (sembrados.includes(b)) {
        const rd = await A5("GET", `/storage/v1/object/authenticated/${b}/${path}`);
        if (rd.ok) fallas.push(`${a.role} LEE ${b}`);
        const sg = await A5("POST", `/storage/v1/object/sign/${b}/${path}`, { body: { expiresIn: 60 } });
        if (sg.ok) fallas.push(`${a.role} FIRMA ${b}`);
        await A5("DELETE", `/storage/v1/object/${b}/${path}`);
        const sigue = await http("GET", `/storage/v1/object/${b}/${path}`, {});
        if (!sigue.ok && sigue.status !== 400 && sigue.status !== 404) fallas.push(`${a.role} BORRÓ ${b}?`);
      }
      const ls = await A5("POST", `/storage/v1/object/list/${b}`, { body: { prefix: `${B.company}/`, limit: 20 } });
      if (ls.ok && Array.isArray(ls.json) && ls.json.length) fallas.push(`${a.role} LISTA ${b}`);
      const nuevo = await A5("POST", `/storage/v1/object/${b}/${B.company}/${B.site}/intruso-${a.role}.jpg`, { headers: { "Content-Type": "image/jpeg" }, body: jpg });
      if (nuevo.ok) { fallas.push(`${a.role} SUBE a B en ${b}`); await http("DELETE", `/storage/v1/object/${b}/${B.company}/${B.site}/intruso-${a.role}.jpg`, {}); }
    }
  }
  for (const b of sembrados) {
    const still = await http("GET", `/storage/v1/object/${b}/${B.company}/${B.site}/matriz-secreto.jpg`, {});
    if (!still.ok) fallas.push(`el archivo de B en ${b} ya no está (alguien lo borró)`);
    await http("DELETE", `/storage/v1/object/${b}/${B.company}/${B.site}/matriz-secreto.jpg`, {});
  }
  cierraFase("5 almacenamiento");
  add("5 almacenamiento", `leer, firmar, listar, subir y borrar en la carpeta de B (${buckets.length} buckets × 3 roles: ${buckets.join(", ")})`, fallas.length === 0, fallas.length ? fallas.join("; ") : `sin accesos cruzados (${sembrados.length}/${buckets.length} buckets con archivo sembrado)`);
}

// ---------- 6. admin-users ----------
{
  // Qué contestó la función (su propio texto de error, corto): sin esto un 401 y un 403 se leen igual en el informe.
  const dijo = (r) => `(${String(r.json?.error ?? r.json?.message ?? r.json?.msg ?? "").replace(/[^\p{L}\p{N} .,:]/gu, "").slice(0, 60)})`;
  const adm = users["A.company_admin"], g = users["A.guard"];
  await entran("6 admin-users", [adm, g]);
  const mk = await http("POST", "/functions/v1/admin-users", { key: AN, jwt: adm.jwt, body: { action: "create_user", role: "guard", company_id: B.company, full_name: "Intruso", username: "intruso_" + randomBytes(3).toString("hex"), password: rnd() } });
  add("6 admin-users", "admin de A crea un guarda en la empresa B", rechazo(mk), `respuesta ${mk.status} ${dijo(mk)}`);
  const rp = await http("POST", "/functions/v1/admin-users", { key: AN, jwt: adm.jwt, body: { action: "reset_password", user_id: B.admin, password: rnd() } });
  const sigue = await http("POST", "/auth/v1/token?grant_type=password", { key: AN, body: { email: users["B.company_admin"].email, password: users["B.company_admin"].password } });
  add("6 admin-users", "admin de A cambia la clave del admin de B", rechazo(rp) && sigue.ok, `respuesta ${rp.status} ${dijo(rp)}; el admin de B ${sigue.ok ? "sigue entrando con su clave" : "YA NO ENTRA"}`);
  const gk = await http("POST", "/functions/v1/admin-users", { key: AN, jwt: g.jwt, body: { action: "create_user", role: "company_admin", company_id: co.A, full_name: "Ascenso", email: `ascenso-${randomBytes(3).toString("hex")}@staging.example.com`, password: rnd() } });
  add("6 admin-users", "un guarda crea un administrador (en su propia empresa)", rechazo(gk), `respuesta ${gk.status} ${dijo(gk)}`);
  const gr = await http("POST", "/functions/v1/admin-users", { key: AN, jwt: g.jwt, body: { action: "reset_password", user_id: users["A.company_admin"].id, password: rnd() } });
  const adm2 = await http("POST", "/auth/v1/token?grant_type=password", { key: AN, body: { email: adm.email, password: adm.password } });
  add("6 admin-users", "un guarda cambia la clave de su administrador", rechazo(gr) && adm2.ok, `respuesta ${gr.status} ${dijo(gr)}`);
}

// ---------- 7. freno de intentos (solo tras publicar las funciones nuevas) ----------
if (process.env.VERIFICAR_FRENO === "1") {
  for (const [fn, body] of [["gate-link", { code: "ABCDEFGH" }], ["resident-invite", { token: "x".repeat(24) }]]) {
    const codes = [];
    for (let i = 0; i < 25; i++) codes.push((await http("POST", `/functions/v1/${fn}`, { key: AN, body })).status);
    add("7 freno", `${fn}: 25 intentos seguidos desde la misma IP`, codes.includes(429), `códigos: ${[...new Set(codes)].join(",")}`, "Media");
  }
} else sinComprobar("7 freno", "freno de gate-link / resident-invite", "se comprueba tras fusionar (cuando el staging ya tiene las funciones nuevas)", true);

// ---------- informe ----------
const fallas = results.filter((r) => !r.ok);
let md = `## Matriz de roles (${LOCAL ? "base propia del PR" : "staging"})\n\n| Fase | Prueba | Resultado | Detalle |\n|---|---|---|---|\n`;
for (const r of results) md += `| ${r.fase} | ${r.prueba} | ${r.aviso ? "**SIN COMPROBAR**" : r.ok ? "resistió" : "**FALLÓ**"} | ${r.detalle.replace(/\|/g, "/")} |\n`;
const avisos = results.filter((r) => r.aviso);
for (const r of avisos) console.log(`::warning title=Matriz de roles::${r.detalle}`); // se ve en la página del PR
md += `\n**${results.length - fallas.length - avisos.length} de ${results.length} resistieron; ${fallas.length} fallaron; ${avisos.length} sin comprobar.** Catálogo: ${tables.length} tablas, ${lista.length} funciones${catalogo ? " (leído de la base)" : ""}.\n`;
md += `\nLímite: las llamadas a funciones usan datos de B elegidos por el nombre del parámetro; una función que rechaza el dato por forma antes de revisar permisos cuenta como "resistió". Complementa, no reemplaza, las pruebas SQL por rol.\n`;
console.log(md);
if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, md);
writeFileSync("matriz-roles-informe.md", md);
process.exit(fallas.length ? 1 : 0);
