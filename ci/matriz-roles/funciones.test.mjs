// node --test ci/matriz-roles/   (sin staging ni claves)
import test from "node:test";
import assert from "node:assert/strict";
import { ID_DEL_TELEFONO, filtra, llamadas } from "./funciones.mjs";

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
