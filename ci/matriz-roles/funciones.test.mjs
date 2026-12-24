// node --test ci/matriz-roles/   (sin staging ni claves)
import test from "node:test";
import assert from "node:assert/strict";
import { BOLETO_DE_UN_USO, ID_DEL_TELEFONO, abiertaSinPermiso, filtra, llamadas, llaveInventada, noEsta, rechazaLlave, rechazo, soloAviso } from "./funciones.mjs";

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
test("una función de servidor caída o que no contesta no cuenta como rechazo", () => {
  for (const status of [0, 500, 502, 503]) assert.equal(rechazo({ status }), false);
  for (const status of [400, 401, 403]) assert.equal(rechazo({ status }), true);
  assert.equal(rechazo({ status: 200 }), false);
});
