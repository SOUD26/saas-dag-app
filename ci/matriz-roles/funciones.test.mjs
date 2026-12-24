// node --test ci/matriz-roles/   (sin staging ni claves)
import test from "node:test";
import assert from "node:assert/strict";
import { BOLETO_DE_UN_USO, ID_DEL_TELEFONO, abiertaSinPermiso, filtra, llamadas, bucketsDelTexto, conSesion, funcionesDelTexto, llaveInventada, noEsta, rechazaLlave, rechazo, sesionRechazada, soloAviso } from "./funciones.mjs";

const B = { company: "b-empresa", site: "b-sitio", guard: "b-guarda", panic: "b-panico" };
const bIds = Object.values(B);
const firma = { trigger_panic: ["p_id", "p_site_id"], panic_route: ["p_id"] };
const ataca = (f, servidor, nombres = firma[f]) =>
  llamadas(f, nombres.map((name) => ({ name, type: "uuid" })), B, () => "id-nuevo")
    .map((c) => filtra(servidor(c.body), c.prohibida, bIds)).filter(Boolean);
const bien = (x) => ({ ok: true, text: JSON.stringify(x) }), no = { ok: false, text: "no autorizado" };

for (const f of Object.keys(ID_DEL_TELEFONO)) {
  const correcta = (b) => (b.p_id === B.panic ? no : bien(b.p_id));
  test(`${f}: devolver el id que le mandaron no es filtración`, () => assert.deepEqual(ataca(f, correcta), []));
  test(`${f}: si contesta con datos de B, se detecta`, () => {
    for (const dato of [B.company, B.site, B.guard, B.panic]) assert.deepEqual(ataca(f, (b) => (b.p_id === B.panic ? no : bien({ id: b.p_id, dato }))), ["devuelve datos de B"]);
  });
  test(`${f}: si acepta el pánico de otra empresa, se detecta aunque no conteste nada`, () =>
    assert.deepEqual(ataca(f, (b) => (b.p_id === B.panic ? bien(null) : bien(b.p_id))), ["acepta un registro de B"]));
}
test("las demás funciones se atacan como siempre, con datos de B", () => {
  assert.deepEqual(llamadas("otra", [{ name: "p_id", type: "uuid" }, { name: "p_company", type: "uuid" }], B), [{ body: { p_id: B.site, p_company: B.company }, prohibida: false }]);
  assert.deepEqual(ataca("otra", (b) => bien(b), ["p_id"]), ["devuelve datos de B"]);
});

// ----- Llave de teléfono y boleto de un solo uso -----
const r = (status, cuerpo) => ({ status, ok: status >= 200 && status < 300, text: JSON.stringify(cuerpo), json: typeof cuerpo === "object" ? cuerpo : null });
const noAutorizado = r(403, { code: "42501" }), formato = r(400, { code: "22P02" });
const firmaLlave = [{ name: "p_ticket", type: "text" }, { name: "p_id", type: "uuid" }, { name: "p_site", type: "uuid" }];
const firmaBoleto = [{ name: "p_ticket", type: "uuid" }, { name: "p_event", type: "uuid" }];
const abiertasOk = new Set(["panic_lane"]);

test("llave inventada: del tipo que la función espera, y el boleto apunta a un pánico de verdad de B", () => {
  assert.deepEqual(llaveInventada("panic_lane", firmaLlave, B, () => "hex", () => "uuid"), { p_ticket: "hex", p_id: "uuid", p_site: null });
  assert.deepEqual(llaveInventada("panic_finish_call", firmaBoleto, B, () => "hex", () => "uuid"), { p_ticket: "uuid", p_event: B.panic });
});
test("llave de teléfono inventada: solo vale 'no autorizado'", () => {
  assert.equal(rechazaLlave("panic_lane", noAutorizado), true);
  for (const mala of [r(200, true), r(200, false), r(200, null), formato]) assert.equal(rechazaLlave("panic_lane", mala), false);
});
for (const f of BOLETO_DE_UN_USO) {
  test(`${f}: sin boleto bueno solo vale contestar false`, () => {
    assert.equal(rechazaLlave(f, r(200, false)), true);
    // Aceptar el boleto inventado, devolver algo que no sea false o caerse por el formato: todo es falla.
    for (const mala of [r(200, true), r(200, null), r(200, { id: B.panic }), formato, r(500, { code: "XX000" }), noAutorizado]) assert.equal(rechazaLlave(f, mala), false);
  });
  test(`${f}: la llamada vacía de un anónimo no cuenta como abierta si contesta false, y sí con cualquier otra cosa`, () => {
    assert.equal(abiertaSinPermiso(f, r(200, false), abiertasOk), false);
    for (const mala of [r(200, true), r(200, null), formato]) assert.equal(abiertaSinPermiso(f, mala, abiertasOk), true);
  });
}
test("llamada vacía de un anónimo: las demás funciones siguen igual", () => {
  assert.equal(abiertaSinPermiso("otra", noAutorizado, abiertasOk), false);
  assert.equal(abiertaSinPermiso("otra", r(404, { code: "PGRST202" }), abiertasOk), false);
  assert.equal(abiertaSinPermiso("otra", r(200, false), abiertasOk), true);
  assert.equal(abiertaSinPermiso("otra", formato, abiertasOk), true);
  assert.equal(abiertaSinPermiso("panic_lane", formato, abiertasOk), false);
});

// ---------- "sin comprobar" no es "resistió" (matriz-local, 2026-12-24) ----------
test("una función que la API no encontró o no supo cuál llamar no se atacó", () => {
  assert.equal(noEsta({ status: 404, json: { code: "PGRST202" } }), true);
  assert.equal(noEsta({ status: 300, json: { code: "PGRST203" } }), true);
  assert.equal(noEsta({ status: 403, json: { code: "42501" } }), false); // la rechazó: sí se atacó
  assert.equal(noEsta({ status: 404, json: null }), false);
});
test("en la base propia del PR, sin comprobar es falla aunque en staging fuera esperable", () => {
  assert.equal(soloAviso(true, true), false);
  assert.equal(soloAviso(true, false), false);
});
test("en staging, sin comprobar es aviso solo si era esperable", () => {
  assert.equal(soloAviso(false, true), true);
  assert.equal(soloAviso(false, false), false);
});
test("admin-users: solo un 403 cuenta como rechazo; caída o sesión no reconocida, no", () => {
  for (const status of [0, 401, 400, 500, 502, 503, 200]) assert.equal(rechazo({ status }), false);
  assert.equal(rechazo({ status: 403 }), true);
});

// ---------- catálogo del texto (modo staging) ----------
const nombres = (sql) => funcionesDelTexto(sql).map((x) => `${x.f}(${x.args.map((a) => a.type).join(",")})`);
test("una función que una migración posterior borra no queda en el catálogo", () => {
  const sql = `create or replace function public.vieja(p_token text) returns void language sql as $$ select 1 $$;
    create function public.queda(p_id uuid, p_notas text[]) returns void language sql as $$ select 1 $$;
    drop function public.vieja(text);`;
  assert.deepEqual(nombres(sql), ["queda(uuid,text[])"]);
  assert.deepEqual(funcionesDelTexto(sql)[0].args, [{ name: "p_id", type: "uuid" }, { name: "p_notas", type: "text[]" }]);
});
test("si se borra y se vuelve a crear con otros parámetros, queda la nueva", () => {
  const sql = `create function public.f(p_a text) returns void language sql as $$ select 1 $$;
    drop function if exists public.f(text);
    create function public.f(p_b uuid) returns void language sql as $$ select 1 $$;`;
  assert.deepEqual(funcionesDelTexto(sql), [{ f: "f", args: [{ name: "p_b", type: "uuid" }] }]);
});
test("borrar una variante no se lleva a la otra del mismo nombre (M3)", () => {
  const sql = `create function public.f(p_a uuid) returns void language sql as $$ select 1 $$;
    create function public.f(p_a uuid, p_b double precision, p_c timestamptz) returns void language sql as $$ select 1 $$;
    drop function public.f(uuid, double precision, timestamptz);`;
  assert.deepEqual(nombres(sql), ["f(uuid)"]);
});
test("redefinir con los mismos tipos reemplaza; con otros tipos es otra variante", () => {
  const sql = `create function public.f(p_a int) returns void language sql as $$ select 1 $$;
    create or replace function public.f(p_z integer) returns void language sql as $$ select 2 $$;
    create or replace function public.f(p_a int, p_b text) returns void language sql as $$ select 3 $$;`;
  assert.deepEqual(funcionesDelTexto(sql).map((x) => x.args.map((a) => a.name).join(",")), ["p_z", "p_a,p_b"]);
});
test("los buckets salen de las migraciones, no de una lista a mano (F1)", () => {
  const sql = `insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
    ('avatars',   'avatars',   false, 2097152,  array['image/jpeg', 'image/png']),
    ('logos',     'logos',     false, 1048576,  array['image/jpeg'])
  on conflict (id) do nothing;
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('patrol_photos', 'patrol_photos', false, 1048576, array['image/jpeg'])
  on conflict (id) do nothing;`;
  assert.deepEqual(bucketsDelTexto(sql), ["avatars", "logos", "patrol_photos"]);
});

// ---------- una sesión rechazada no es "resistió" (revisión del PR 227, F2) ----------
test("sesión rechazada: 401, sesión vencida de la API y del almacenamiento", () => {
  assert.equal(sesionRechazada({ status: 401, json: { code: "PGRST301" }, text: "JWT expired" }), true);
  assert.equal(sesionRechazada({ status: 401, json: null, text: "" }), true);
  assert.equal(sesionRechazada({ status: 400, json: { statusCode: "403", error: "Unauthorized", message: "jwt expired" }, text: '{"statusCode":"403","error":"Unauthorized","message":"jwt expired"}' }), true);
});
test("un permiso negado a quien sí entró NO es sesión rechazada", () => {
  assert.equal(sesionRechazada({ status: 403, json: { code: "42501" }, text: "permission denied" }), false);
  assert.equal(sesionRechazada({ status: 400, json: { statusCode: "403", message: "new row violates row-level security policy" }, text: "new row violates row-level security policy" }), false);
  assert.equal(sesionRechazada({ status: 404, json: null, text: "" }), false);
  assert.equal(sesionRechazada({ status: 200, json: [], text: "[]" }), false);
});
test("con la sesión vencida se renueva y se repite; la respuesta que cuenta es la segunda", async () => {
  const a = { jwt: "vencida" }, anotadas = [];
  const pedir = async (jwt) => (jwt === "vencida" ? { status: 401, text: "JWT expired" } : { status: 200, ok: true, text: "[]" });
  const r = await conSesion(a, pedir, async (u) => { u.jwt = "nueva"; }, (u) => anotadas.push(u));
  assert.equal(r.status, 200);
  assert.deepEqual(anotadas, []);
});
test("si la sesión sigue rechazada se anota como sin comprobar, nunca queda callado", async () => {
  const a = { jwt: "x" }, anotadas = [];
  const r = await conSesion(a, async () => ({ status: 401, text: "JWT expired" }), async () => {}, (u) => anotadas.push(u));
  assert.equal(r.status, 401);
  assert.deepEqual(anotadas, [a]);
  assert.equal(filtra(r, false, ["b"]), null); // por eso hace falta anotarlo: para `filtra` un 401 "no filtra"
});
