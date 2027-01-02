// VUELVE LA SEÑAL PARA MUCHOS A LA VEZ, POR INTERNET (docs/disenos/la-puerta-del-cuaderno.md, caso C22). Lo mismo que mide
// supabase/tests/dos_conexiones/vuelta_de_muchos.sh dentro de la base, aquí entrando como un teléfono: por la dirección pública, con la llave
// del cuaderno y sin sesión. Pasa si el pánico y el "Voy" quedan guardados en menos de 1 segundo en 95 de cada 100 y nunca en más de 3; no falla
// ningún latido; no se pierde ni se repite ninguna anotación; y todo sube en menos de 30 minutos.
// Uso: node medir.mjs CASO.json RESULTADO.json   (entorno: API_URL, ANON_KEY, CLAVE, NOTAS, CADA, MINUTOS). Lo lanza correr.sh, que prepara y cierra.
import { readFileSync, writeFileSync } from "node:fs";
import { randomBytes, randomUUID } from "node:crypto";
const { API_URL, ANON_KEY, CLAVE } = process.env;
const NOTAS = +(process.env.NOTAS || 200), CADA = +(process.env.CADA || 5) * 1000, TOPE = +(process.env.MINUTOS || 30) * 60_000, PANICOS_MINIMO = 20, MINIMO = +(process.env.MINIMO || 65) * 1000;
const { empresa, telefonos } = JSON.parse(readFileSync(process.argv[2], "utf8"));
const espera = (ms) => new Promise((r) => setTimeout(r, ms));
const inicio = Date.now(), hace = () => Date.now() - inicio;
const fallos = {};
const anota = (que, motivo) => { const k = `${que}: ${motivo}`; fallos[k] = (fallos[k] || 0) + 1; };

async function pide(ruta, cuerpo, sesion, tope = 20_000) {
  const t0 = performance.now();
  try {
    const r = await fetch(API_URL + ruta, { method: "POST", body: cuerpo instanceof FormData ? cuerpo : JSON.stringify(cuerpo), signal: AbortSignal.timeout(tope),
      headers: { apikey: ANON_KEY, ...(cuerpo instanceof FormData ? {} : { "Content-Type": "application/json" }), ...(sesion || ANON_KEY.startsWith("eyJ") ? { Authorization: `Bearer ${sesion || ANON_KEY}` } : {}) } });
    const texto = await r.text();
    let dato = null; try { dato = JSON.parse(texto); } catch { /* una página de error no es JSON */ }
    return { ok: r.ok, dato, ms: performance.now() - t0, motivo: r.ok ? "" : `${r.status} ${dato?.code || ""} ${String(dato?.message || "").slice(0, 80)}`.trim() };
  } catch (e) { return { ok: false, dato: null, ms: performance.now() - t0, motivo: e.name === "TimeoutError" ? `sin respuesta en ${tope / 1000} s` : `sin conexión (${e.cause?.code || e.name})` }; }
}
const rpc = (f, cuerpo, sesion) => pide(`/rest/v1/rpc/${f}`, cuerpo, sesion);

// Lo que cada teléfono guardó sin señal: novedades, visitas y la ubicación de una novedad, cada 20 segundos.
function cuaderno(t) {
  const notas = [];
  for (let i = 1; i <= NOTAS; i++) {
    const id = randomUUID(), dicho = inicio - ((NOTAS - i + 1) * 20 + 60) * 1000;
    const [kind, data] = i % 4 === 0 ? ["entry", { p_id: id, p_site_id: t.sitio, p_post_id: t.garita, p_data: { kind: "pedestrian", person_name: "Visita" } }]
      : i % 4 === 3 ? ["evidence", { p_id: id, p_kind: "log", p_ref_id: notas[i - 2].id, p_site_id: t.sitio, p_lat: t.lat, p_lng: t.lng, p_accuracy_m: 10, p_is_mocked: false }]
      : ["log", { p_id: id, p_site_id: t.sitio, p_post_id: t.garita, p_category: "novedad", p_body: `Novedad ${i}`, p_device_id: null, _label: "Novedad", _site: t.sitio }];
    notas.push({ id, kind, data, dicho });
  }
  return notas;
}
let subidas = 0, reintentos = 0, repetidasAProposito = 0;
// Cuándo manda cada teléfono (docs/disenos/la-puerta-del-cuaderno.md, "Cómo vuelve el teléfono"): el primer envío, en un momento al azar de la
// primera pasada; sin respuesta, espera una pasada, después dos, después cuatro, hasta 5 minutos, siempre con una parte al azar.
const PASADA = 45_000, ESPERA_MAXIMA = 300_000;
const trasSilencio = (veces) => Math.min(PASADA * 2 ** (veces - 1), ESPERA_MAXIMA) * (0.5 + Math.random() / 2);
// Un teléfono: de una en una y en orden. "Otra vez" espera lo que le digan; sin respuesta, la misma anotación con el mismo id. No se rinde.
async function sube(t) {
  let callada = 0;
  await espera(Math.random() * PASADA);
  for (const n of cuaderno(t)) {
    for (;;) {
      if (hace() > TOPE) return;
      const manda = () => rpc("note_send", { p_id: n.id, p_kind: n.kind, p_data: n.data, p_said: new Date(n.dicho).toISOString(),
        p_clock: { age_s: Math.round((Date.now() - n.dicho) / 1000) }, p_key: t.llave });
      const r = await manda();
      if (!r.ok) { anota("anotación", r.motivo); reintentos++; await espera(trasSilencio(++callada)); continue; }
      callada = 0;
      if (["aplicada", "no_aplicada", "por_revisar"].includes(r.dato?.answer)) {
        subidas++;
        // Una de cada 20: la respuesta se perdió en el camino y el teléfono la manda otra vez.
        if (subidas % 20 === 0) { repetidasAProposito++; const otra = await manda(); if (!otra.ok) anota("anotación repetida", otra.motivo); }
        break;
      }
      reintentos++; await espera(Math.max(1, r.dato?.wait_s || 0) * 1000);
    }
  }
}
let fin = false, latidos = 0, latidosMal = 0;
async function late(t) {
  await espera(Math.random() * 60_000);
  while (!fin) {
    const r = await rpc("guard_beat_ticket", { p_ticket: t.llave_panico, p_id: randomUUID(), p_at: new Date().toISOString(), p_lat: t.lat, p_lng: t.lng, p_accuracy_m: 10, p_battery: 80,
      p_charging: false, p_perms: { location: "ok", gps_on: true }, p_is_mocked: false, p_phone_key: t.telefono, p_app_build: "9", p_slept_from: null, p_phone_model: "x", p_android: "10", p_power: null });
    latidos++; if (!r.ok || r.dato?.stored !== true) { latidosMal++; anota("latido", r.motivo || JSON.stringify(r.dato).slice(0, 80)); }
    for (let s = 0; s < 60 && !fin; s++) await espera(1000);
  }
}
const panicos = [], voy = [];
async function auxilio() {
  const vueltas = [];
  for (let i = 0; !fin || i < PANICOS_MINIMO; i++) {
    vueltas.push((async (t) => {
      // La entrada del compañero no se mide: ya estaba dentro de la app.
      const s = await pide("/auth/v1/token?grant_type=password", { email: `${t.juan}@prueba.invalid`, password: CLAVE });
      if (!s.ok) anota("entrada del compañero", s.motivo);
      const id = randomUUID();
      const p = await rpc("trigger_panic_ticket", { p_ticket: t.llave_panico, p_id: id, p_site_id: t.sitio, p_post_id: t.garita, p_lat: t.lat, p_lng: t.lng, p_happened_at: new Date().toISOString() });
      panicos.push(p.ok ? p.ms : 99999); if (!p.ok) anota("pánico", p.motivo);
      const v = await rpc("panic_coming", { p_id: id }, s.dato?.access_token);
      const bien = v.ok && v.dato?.ok === true;
      voy.push(bien ? v.ms : 99999); if (!bien) anota("Voy", v.motivo || JSON.stringify(v.dato).slice(0, 80));
    })(telefonos[i % telefonos.length]));
    await espera(CADA);
  }
  await Promise.all(vueltas);
}
const sigue = setInterval(() => console.log(`${Math.round(hace() / 1000)} s: ${subidas} de ${telefonos.length * NOTAS} anotaciones, ${panicos.length} pánicos, ${latidos} latidos, ${reintentos} "otra vez"`), 30_000);
const latiendo = telefonos.map(late), pidiendo = auxilio();
await Promise.all(telefonos.map(sube));
const tardo = Math.round(hace() / 1000);
if (hace() < MINIMO) await espera(MINIMO - hace()); // que cada teléfono alcance a latir
fin = true; await Promise.all([pidiendo, ...latiendo]); clearInterval(sigue);
// La foto más pesada que su cajón acepta (visitor_docs, 3 MB), como la manda la app: primero el archivo por note-photo y después la anotación
// (docs/disenos/la-app-sube-por-la-puerta.md). Con todo lo demás terminado, para que nada se mezcle.
const FOTO = 3 * 1024 * 1024;
async function fotoPesada(t) {
  const visita = randomUUID(), id = randomUUID(), said = new Date().toISOString(), clock = { age_s: 0 };
  const data = { entry_id: visita, path: `${empresa}/${t.sitio}/${visita}.jpg`, _after: visita };
  const nota = (p_id, p_kind, p_data) => rpc("note_send", { p_id, p_kind, p_data, p_said: said, p_clock: clock, p_key: t.llave });
  const ingreso = await nota(visita, "entry", { p_id: visita, p_site_id: t.sitio, p_post_id: t.garita, p_data: { kind: "pedestrian", person_name: "Visita" } });
  const f = new FormData();
  f.set("note", JSON.stringify({ id, kind: "photo", data, said, clock, key: t.llave }));
  f.set("photo", new Blob([randomBytes(FOTO)], { type: "image/jpeg" }), `${id}.jpg`);
  const subida = await pide("/functions/v1/note-photo", f, null, 60_000); // lo mismo que espera la app
  if (subida.dato?.saved !== true) anota("foto pesada", subida.motivo || JSON.stringify(subida.dato).slice(0, 80));
  const puesta = await nota(id, "photo", data);
  return { kb: FOTO / 1024, ms: Math.round(subida.ms), guardada: subida.dato?.saved === true, respuestas: [ingreso, puesta].map((r) => r.dato?.answer ?? r.motivo) };
}
const foto = await fotoPesada(telefonos[0]);
const mide = (v) => { const o = [...v].sort((a, b) => a - b); return { veces: o.length, medio: Math.round(o[Math.ceil(o.length * 0.5) - 1]), p95: Math.round(o[Math.ceil(o.length * 0.95) - 1]), peor: Math.round(o.at(-1)) }; };
writeFileSync(process.argv[3], JSON.stringify({ telefonos: telefonos.length, notas: NOTAS, total: telefonos.length * NOTAS, subidas, tardo, reintentos, repetidasAProposito, latidos, latidosMal, panico: mide(panicos), voy: mide(voy), foto, fallos }));
