// C23 de docs/disenos/la-puerta-del-cuaderno.md. Contra un Storage de verdad: ci/matriz-roles/fotos-cuaderno.mjs.
import assert from "node:assert/strict";
import { guarda, lee, sesion } from "./foto.ts";

const LUGAR = { bucket: "visitor_docs", path: "empresa/sitio/id.jpg" };
const abre = (data: unknown, error: unknown = null) => () => Promise.resolve({ data, error } as never);
const pone = (error: { message: string; statusCode?: string } | null = null) => () => Promise.resolve({ error });
const nunca = () => { throw new Error("no debía guardar"); };

Deno.test("C23: se guarda en el archivo que contestó la base, y en ninguno más", async () => {
  const puestos: string[][] = [];
  const r = await guarda(abre(LUGAR), (b, p) => { puestos.push([b, p]); return Promise.resolve({ error: null }); });
  assert.deepEqual(puestos, [["visitor_docs", "empresa/sitio/id.jpg"]]);
  assert.deepEqual(r, { status: 200, body: { ...LUGAR, saved: true } });
});

Deno.test("C23: si ya hay un archivo ahí, no se cambia: la foto ya está", async () => {
  for (const e of [{ message: "The resource already exists", statusCode: "409" }, { message: "The resource already exists" }]) {
    assert.deepEqual(await guarda(abre(LUGAR), pone(e)), { status: 200, body: { ...LUGAR, saved: true } });
  }
});

Deno.test("C23: lo que la base no deja no se guarda, y el teléfono recibe el motivo", async () => {
  for (const b of [{ answer: "espera", reason: "x" }, { answer: "otra_vez", wait_s: 9 }, { answer: "no_aplicada", reason: "y" }]) {
    assert.deepEqual(await guarda(abre(b), nunca), { status: 200, body: b });
  }
  assert.deepEqual(await guarda(abre(null, { code: "42501", message: "no autorizado" }), nunca), { status: 400, body: { code: "42501", message: "no autorizado" } });
});

Deno.test("C23: si el archivo no pudo entrar, el teléfono la conserva; si nunca va a entrar, lo sabe", async () => {
  assert.equal((await guarda(abre(LUGAR), pone({ message: "timeout" }))).status, 503);
  assert.equal((await guarda(abre(LUGAR), pone({ message: "x", statusCode: "500" }))).status, 503);
  assert.equal((await guarda(abre(LUGAR), pone({ message: "too large", statusCode: "413" }))).body.code, "22023");
});

Deno.test("C23: la llave pública de la app no cuenta como sesión", () => {
  const con = (a?: string) => sesion(new Request("http://x", { headers: a ? { authorization: a } : {} }));
  assert.equal(con("Bearer aaa.bbb.ccc"), "Bearer aaa.bbb.ccc");
  for (const a of [undefined, "Bearer sb_publishable_xyz", "Bearer ", "aaa.bbb.ccc"]) assert.equal(con(a), null);
});

Deno.test("C23: un envío que pesa demasiado se corta, también si no dice cuánto pesa", async () => {
  const envio = (bytes: number) => {
    const f = new FormData();
    f.set("note", "{}");
    f.set("photo", new File([new Uint8Array(bytes)], "a.jpg"));
    const entero = new Request("http://x", { method: "POST", body: f });
    // Por trozos: sin content-length.
    return new Request("http://x", { method: "POST", body: entero.body, headers: { "content-type": entero.headers.get("content-type")! } });
  };
  assert.equal(envio(10).headers.get("content-length"), null);
  assert.equal(await lee(envio(50_000), 40_000), null);
  assert.equal(((await lee(envio(30_000), 40_000))!.get("photo") as File).size, 30_000);
  await assert.rejects(() => lee(new Request("http://x", { method: "POST", body: "cortado", headers: { "content-type": "multipart/form-data; boundary=x" } }), 40_000));
});
