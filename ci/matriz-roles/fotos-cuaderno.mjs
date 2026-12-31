// C23 de docs/disenos/la-puerta-del-cuaderno.md, contra Storage de verdad: la foto guardada en el teléfono entra solo a su archivo, con la llave del
// cuaderno; no se reemplaza; una subida cortada no deja archivo; y con la llave no se lee nada.
// Solo contra la base de este mismo equipo (matriz-local): MATRIZ_LOCAL=1, STG_URL, STG_ANON_KEY, STG_SERVICE_KEY y MATRIZ_DB_URL.
import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import http from "node:http";

const { STG_URL: URL_, STG_ANON_KEY: AN, STG_SERVICE_KEY: SR, MATRIZ_DB_URL: DB } = process.env;
if (process.env.MATRIZ_LOCAL !== "1" || !/^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(URL_ ?? "") || !/@(127\.0\.0\.1|localhost):/.test(DB ?? "")) {
  console.error("Solo corre contra la base de este mismo equipo."); process.exit(2);
}
let mal = 0;
const t = (que, bien, detalle = "") => { console.log(`${bien ? "ok   " : "FALLA"} ${que}${bien ? "" : ` [${detalle}]`}`); if (!bien) mal = 1; };
const sql = (...c) => execFileSync("psql", [DB, "-qAtX", "-v", "ON_ERROR_STOP=1", ...c], { encoding: "utf8" }).trim();
const COMUN = "supabase/tests/dos_conexiones/comun/";
sql("-f", COMUN + "latido.sql", "-f", COMUN + "puerta.sql", "-c", "grant usage on schema latido, puerta to public",
  "-c", "create table puerta.c as select latido.caso() as c", "-c", "alter table puerta.c add llave text", "-c", "update puerta.c set llave = puerta.llave((c).g, (c).k)",
  "-c", "select puerta.modulos((c).co) from puerta.c", "-c", "update public.sites set visitor_control = true where id = (select (c).s from puerta.c)");
const [co, s, po, llave] = sql("-F", " ", "-c", "select (c).co, (c).s, (c).po, llave from puerta.c").split(" ");

const lee = async (r) => ({ status: r.status, ...(await r.json().catch(() => ({}))) });
const publica = { apikey: AN, Authorization: `Bearer ${AN}` };
const hace = (min) => ({ said: new Date(Date.now() - min * 60000).toISOString(), clock: { age_s: min * 60 } });
const entro = randomUUID(), ruta = `${co}/${s}/${entro}.jpg`;
const foto = { id: randomUUID(), kind: "photo", data: { entry_id: entro, path: ruta }, ...hace(5), key: llave };
const sube = async (nota, texto) => {
  const f = new FormData(); f.set("note", JSON.stringify(nota)); f.set("photo", new Blob([texto], { type: "image/jpeg" }), "f.jpg");
  return lee(await fetch(URL_ + "/functions/v1/note-photo", { method: "POST", headers: publica, body: f }));
};
const manda = async (o) => lee(await fetch(URL_ + "/rest/v1/rpc/note_send", { method: "POST", headers: { ...publica, "Content-Type": "application/json" },
  body: JSON.stringify({ p_id: o.id, p_kind: o.kind, p_data: o.data, p_said: o.said, p_clock: o.clock, p_key: llave }) }));
const hay = async (path) => {
  const r = await fetch(`${URL_}/storage/v1/object/visitor_docs/${path}`, { headers: { apikey: SR, Authorization: `Bearer ${SR}` } });
  return r.ok ? r.text() : null;
};

// Una subida que se corta a la mitad: anuncia más de lo que manda y cierra.
await new Promise((listo) => {
  const u = new URL(URL_ + "/functions/v1/note-photo");
  const r = http.request({ hostname: u.hostname, port: u.port, path: u.pathname, method: "POST", headers: { ...publica, "Content-Type": "multipart/form-data; boundary=zz", "Content-Length": 500000 } });
  r.on("error", () => {}); r.on("close", listo);
  r.write(`--zz\r\nContent-Disposition: form-data; name="note"\r\n\r\n${JSON.stringify(foto)}\r\n--zz\r\nContent-Disposition: form-data; name="photo"; filename="f.jpg"\r\nContent-Type: image/jpeg\r\n\r\nmedia foto`);
  setTimeout(() => r.destroy(), 500);
});
await new Promise((r) => setTimeout(r, 1500));
t("C23 una subida cortada no deja archivo", (await hay(ruta)) === null);
const uno = await sube(foto, "primera");
t("C23 con la llave y sin sesión: la foto queda en su archivo, y al teléfono no se le da ningún enlace ni acceso", uno.saved === true && uno.path === ruta && uno.bucket === "visitor_docs" && Object.keys(uno).length === 4 && (await hay(ruta)) === "primera", JSON.stringify(uno));
const dos = await sube(foto, "segunda");
t("C23 otra vez, antes de aplicarla: se le dice que ya está y no se reemplaza", dos.saved === true && (await hay(ruta)) === "primera", JSON.stringify(dos));
const ingreso = await manda({ id: entro, kind: "entry", data: { p_id: entro, p_site_id: s, p_post_id: po, p_data: { kind: "pedestrian", person_name: "Visita" } }, ...hace(5) });
const puesta = await manda(foto);
t("C23 el ingreso y su foto quedan aplicados", ingreso.answer === "aplicada" && puesta.answer === "aplicada" && sql("-c", `select doc_photo_path from public.access_entries where id = '${entro}'`) === ruta, JSON.stringify([ingreso, puesta]));
const tres = await sube(foto, "tercera"), cuatro = await sube({ ...foto, id: randomUUID() }, "cuarta");
t("C23 ni después de aplicada, ni con otra anotación que apunte a la misma", (await hay(ruta)) === "primera" && !tres.message, JSON.stringify([tres, cuatro]));

const leidas = [];
for (const p of [`object/visitor_docs/${ruta}`, `object/authenticated/visitor_docs/${ruta}`, `object/public/visitor_docs/${ruta}`, `object/sign/visitor_docs/${ruta}?token=${llave}`]) {
  for (const h of [{ apikey: AN, Authorization: `Bearer ${llave}` }, publica]) if ((await fetch(`${URL_}/storage/v1/${p}`, { headers: h })).ok) leidas.push(p.split("/")[1]);
}
t("C23 con la llave no se lee la foto", leidas.length === 0, leidas.join(", "));
const falsa = await sube({ ...foto, id: randomUUID(), key: "0".repeat(64) }, "x");
t("C23 con una llave inventada no se guarda nada", !falsa.saved && falsa.answer === "espera", JSON.stringify(falsa));
const nadie = await sube({ ...foto, id: randomUUID(), key: null }, "x");
t("C23 sin sesión ni llave, tampoco", nadie.status === 400 && nadie.code === "42501", JSON.stringify(nadie));
const sinFoto = await sube({ ...foto, id: randomUUID(), kind: "log" }, "x");
t("C23 lo que no lleva foto no se guarda", sinFoto.status === 400 && sinFoto.code === "22023", JSON.stringify(sinFoto));
process.exit(mal);
