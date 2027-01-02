// SIMULACRO AUTOMÁTICO. Recorre el ciclo de vida de una alerta con varios roles a la vez, mirando la web
// de verdad (la compilada de este PR). Cada paso saca capturas y, si algo no se ve, el chequeo falla.
// Guion completo: docs-proyecto/guion-simulacro.md. Empresa: SOLO "PRUEBA Claude (borrar)", sitio "PRUEBA Sitio B".
const fs = require('fs');
const path = require('path');
const api = require('./api');
const ui = require('./ui');
const setup = require('./setup');
const enVuelo = require('./en-vuelo');

const SITE_GEO = { lat: 14.6407, lng: -90.5133 }; // PRUEBA Sitio B (radio 100 m)
const resultados = [];
let faseActual = '';

// Un paso = una cosa que una persona debe ver. Si falla se anota con captura y el simulacro sigue
// con lo que no depende de ese paso (y al final el chequeo queda en rojo).
async function paso(nombre, personas, fn) {
  const t0 = Date.now();
  process.stdout.write(`▶ ${nombre} ... `);
  try {
    const r = await fn();
    // Un paso puede devolver { noProbado: 'motivo' }: no es verde ni rojo, sale marcado en el informe.
    if (r && r.noProbado) {
      resultados.push({ nombre, ok: true, noProbado: r.noProbado });
      console.log(`NO PROBADO: ${r.noProbado}`);
      return true;
    }
    resultados.push({ nombre, ok: true });
    console.log(`ok (${Math.round((Date.now() - t0) / 1000)} s)`);
  } catch (e) {
    resultados.push({ nombre, ok: false, error: e.message, pantalla: (e.screen || '').replace(/\s+/g, ' ').slice(0, 1200) });
    console.log(`FALLÓ: ${e.message}`);
    // Evidencia: qué pidió cada pantalla a Supabase (fallos, lentas, renovaciones del permiso) y qué llamadas de la prueba tardaron.
    for (const p of personas) if (p.net && p.net.length) console.log(`   red de ${p.role} (últimas):\n     ` + ui.colgadas(p).join('\n     '));
    if (api.lentas.length) console.log('   llamadas de la prueba lentas o sin respuesta:\n     ' + api.lentas.slice(-15).join('\n     '));
    for (const p of personas) await ui.screenshot(p, `FALLO-${slug(nombre)}-${p.role}`).catch(() => {});
    return false;
  }
  for (const p of personas) await ui.screenshot(p, `${String(resultados.length).padStart(2, '0')}-${slug(nombre)}-${p.role}`).catch(() => {});
  return true;
}
const slug = (s) => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, '-').slice(0, 40);

async function esperarAPI(descripcion, fn, { timeout = 600000, cada = 4000 } = {}) {
  const fin = Date.now() + timeout;
  let ultimo;
  while (Date.now() < fin) {
    ultimo = await fn();
    if (ultimo) return ultimo;
    await api.sleep(cada);
  }
  throw new Error(`Se esperó ${Math.round(timeout / 1000)} s y no pasó: ${descripcion}`);
}
// EL PUESTO VACÍO TIENE DOS RELOJES (desde el PR 216) y una sola alerta: si corre primero el del turno sin llegada
// (start_tick) nace "El puesto sigue sin guarda (30 min)" (late_start); si corre primero el del puesto (relief_tick)
// nace "Puesto sin guarda" (relief) y el otro aviso se le suma. Las dos son correctas, así que el simulacro acepta
// cualquiera, pero SIEMPRE exige que sea una sola. Buscar solo late_start ponía el chequeo en rojo al azar.
const TITULO = '(?:El puesto sigue sin guarda \\(30 min\\)|Puesto sin guarda)';
// Solo la fila del SITIO DE LA PRUEBA: en staging otro sitio puede tener su propia roja con el mismo título (la Garita del
// Sitio A, entregada sin que nadie la reciba) y no es una repetida (2026-12-24). La fila dice el título y debajo el
// sitio, solo (supervisor y monitoreo) o tras la hora ("hace 1 min · PRUEBA Sitio B", administrador).
const FILA = `${TITULO}[^\\n]*\\s+(?:[^\\n]*· )?PRUEBA Sitio B`;
const reFila = new RegExp(FILA);
const reFilas = new RegExp(FILA, 'g');
// Abre la fila de ese sitio, no la primera con ese título.
async function abrirFila(p) {
  const t = await ui.text(p);
  const titulos = [...t.matchAll(new RegExp(TITULO, 'g'))];
  const cual = titulos.findIndex((m) => new RegExp(FILA, 'y').test(t.slice(m.index)));
  if (cual < 0) {
    const e = new Error(`No está la fila de "Puesto sin guarda" de PRUEBA Sitio B en la pantalla de ${p.role}`);
    e.screen = t;
    throw e;
  }
  await ui.tapText(p, new RegExp(TITULO), { wait: 4000, cual });
}
const alertasDelPuesto = () => api.rest('admin', `alerts?site_id=eq.${api.SITE}&case_state=neq.closed&source=in.(late_start,relief)&order=created_at.desc&select=id,case_no,title,source,guard_id,severity,attend_state,case_state,alert_card`);
const alertaAbierta = async () => {
  const r = await alertasDelPuesto();
  if (r.length > 1) throw new Error(`El puesto vacío debe tener UNA sola alerta y hay ${r.length}: ${r.map((x) => `${x.source} "${x.title}"`).join(' | ')}`);
  return r[0];
};
// En la base propia del chequeo (nunca en staging ni en la real) se decide cuál reloj corre primero, para que cada
// corrida pruebe siempre el mismo camino: SIMULACRO_PRIMERO = relief | start. Sin esa variable, gana el que corra.
function correrPrimero() {
  const cual = process.env.SIMULACRO_PRIMERO, db = process.env.E2E_DB_URL || '';
  if (!cual) return;
  if (!['relief', 'start'].includes(cual)) throw new Error(`SIMULACRO_PRIMERO debe ser relief o start, no "${cual}"`);
  if (!/@(127\.0\.0\.1|localhost):/.test(db)) throw new Error('SIMULACRO_PRIMERO solo vale con la base local del chequeo (E2E_DB_URL)');
  require('child_process').execFileSync('psql', [db, '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', `select private.${cual}_tick()`], { stdio: ['ignore', 'ignore', 'inherit'] });
  console.log(`  corrió primero el reloj ${cual}_tick`);
}
const diaGT = (ms) => new Date(ms - 6 * 3600e3).toISOString().slice(0, 10); // el día en Guatemala (UTC-6)
const cuenta = (txt, re) => (txt.match(re) || []).length;

// Mira la pantalla de alguien hasta que aparezca lo que debe verse. El administrador y monitoreo
// se actualizan con el botón "Actualizar": si todavía no está, se vuelve a tocar y se mira otra vez.
// La conversación baja sola al último mensaje y la tarjeta de quién va puede quedar arriba, fuera de la vista: primero se exige el
// mensaje nuevo a la vista y después se sube a leer la tarjeta, como haría la persona. Si entra otro mensaje, vuelve a bajar: se sube otra vez.
async function verEnConversacion(p, mensaje, tarjeta, { timeout }) {
  const fin = Date.now() + timeout;
  await ui.see(p, mensaje, { timeout });
  for (;;) {
    await p.page.mouse.move(550, 400);
    await p.page.mouse.wheel(0, -4000);
    const queda = fin - Date.now();
    try { return await ui.see(p, tarjeta, { timeout: Math.max(1500, Math.min(5000, queda)) }); } catch (e) { if (queda <= 0) throw e; }
  }
}
async function verRefrescando(p, re, { timeout = 75000 } = {}) {
  const fin = Date.now() + timeout;
  let ultimo = '';
  let recargado = false;
  // `re` puede ser una expresión o una función (texto → verdadero/falso) para exigir también lo que NO debe verse.
  const ok = (t) => (typeof re === 'function' ? re(t) : re.test(t));
  while (Date.now() < fin) {
    ultimo = await ui.text(p);
    if (ok(ultimo)) return ultimo;
    await ui.tap(p, /^Actualizar/, { wait: 1000, timeout: 3000 }).catch(() => {});
    if (typeof re === 'function') { await p.page.waitForTimeout(3000); ultimo = await ui.text(p); }
    else await ui.see(p, re, { timeout: 6000 }).then((t) => { ultimo = t; }).catch(() => {});
    if (ok(ultimo)) return ultimo;
    // Si "Actualizar" no basta, se recarga la página entera una vez a mitad de la espera.
    if (!recargado && Date.now() > fin - timeout / 2) {
      recargado = true;
      await ui.recargar(p).catch(() => {});
      await ui.tap(p, /^Alertas/, { wait: 2500, timeout: 5000 }).catch(() => {});
      ultimo = await ui.text(p);
      if (ok(ultimo)) { console.log(`  (a ${p.role} hubo que recargarle la página para ver el cambio)`); return ultimo; }
    }
  }
  const e = new Error(`No se ve ${typeof re === 'function' ? 'el estado nuevo' : re} en la pantalla de ${p.role}`);
  e.screen = ultimo;
  throw e;
}
// Las pantallas que se abren encima (detalle de alerta) tapan el aviso de pánico: se vuelve a Inicio.
async function irAInicio(p) {
  await ui.tap(p, /^Atrás/, { wait: 1500, timeout: 2500 }).catch(() => {});
  await ui.tap(p, /^Inicio/, { wait: 2500, timeout: 8000 }).catch(() => {});
}
// La hoja del aviso se cierra tocando la sombra de afuera (Escape no siempre la cierra).
async function cerrarHoja(p) {
  for (let i = 0; i < 3; i++) {
    await p.page.keyboard.press('Escape');
    await p.page.waitForTimeout(600);
    if (!/Abrir la conversación con el guarda|Conversación con el guarda/.test(await ui.text(p))) return;
    await p.page.mouse.click(30, 450);
    await p.page.waitForTimeout(900);
    if (!/Abrir la conversación con el guarda|Conversación con el guarda/.test(await ui.text(p))) return;
  }
  throw new Error('No se pudo cerrar la hoja del aviso del administrador');
}
async function escribir(p, textoNota) {
  const caja = p.page.getByRole('textbox').last();
  await caja.click();
  await p.page.waitForTimeout(500);
  await p.page.keyboard.type(textoNota, { delay: 15 });
}

(async () => {
  console.log('Preparando…');
  await api.rpc('admin', 'set_cover_arrival_minutes', { p_minutes: 5 }); // la empresa de prueba espera 5 min (no 45)
  await ui.launch();
  // El supervisor empieza lejos: la llegada se marca sola en cuanto su ubicación entra al sitio (contrato de turnos, R17).
  const LEJOS = { ...SITE_GEO, lat: SITE_GEO.lat + 0.1 };
  const sup = await ui.person('supervisor', { geo: LEJOS });
  const ubicar = (p, g) => p.page.context().setGeolocation({ latitude: g.lat, longitude: g.lng, accuracy: 10 });
  const adm = await ui.person('admin');
  const mon = await ui.person('monitoreo');
  const todos = [adm, sup, mon];

  // La página abierta escucha las alarmas: cada rol lee en su franja si este navegador suena, la activa con un toque
  // y el servidor lo cuenta como alguien que puede enterarse (sin eso, la alarma sube de inmediato al administrador).
  let webEscucha = false;
  await paso('0. La página de cada rol dice si suena, se activa con un toque y el servidor la cuenta', todos, async () => {
    // Las funciones llegan con la migración de este mismo PR, que en staging se aplica AL FUSIONAR: antes de eso
    // la página no tiene a quién preguntar y el paso no se puede probar (en la base local sí: lleva la migración).
    const hay = await api.rpc('admin', 'alert_rings', { p_alert: api.uuid() }).catch((e) => {
      if (e && (e.status === 404 || /PGRST202/.test(String(e.message)))) return null;
      throw e;
    });
    if (hay === null) {
      return { noProbado: 'la migración de este PR se aplica al fusionar; la página que suena se prueba en el simulacro siguiente' };
    }
    for (const per of todos) {
      // Recién cargada, el navegador no deja sonar hasta que haya un toque: la franja lo dice en rojo.
      const t = await ui.see(per, /Este navegador todavía NO suena|Sin sonido: una alarma ahora no se oye|notificaciones están bloqueadas|Falta permitir las notificaciones/, { timeout: 30000 });
      if (/Este navegador todavía NO suena/.test(t)) await ui.tap(per, 'Activar sonido y avisos', { wait: 1500 });
      else if (/Sin sonido: una alarma ahora no se oye/.test(t)) await ui.tap(per, 'Activar sonido', { wait: 1500 });
      // El navegador de la prueba no permite notificaciones: con sonido, la franja debe decir justo eso (nunca "todo bien").
      await ui.see(per, /Las notificaciones están bloqueadas en este navegador|Este navegador suena con pánicos/, { timeout: 20000 });
    }
    await esperarAPI('el servidor cuenta las tres páginas abiertas como quien recibe', async () => {
      const filas = await api.rpc('admin', 'company_push_status', {});
      const oye = (rol) => (filas || []).some((f) => f.role === rol && f.web === true);
      return oye('company_admin') && oye('supervisor') && oye('monitoreo') ? true : null;
    }, { timeout: 60000, cada: 3000 });
    webEscucha = true;
  });

  // El turno sin llegada se carga AHORA, con las páginas ya escuchando: si naciera antes, nadie podría enterarse
  // y la regla nueva lo subiría de inmediato al administrador (otro recorrido, que cubren las pruebas de la base).
  const turno = await setup.createShift();
  console.log(`  turno sin llegada ${turno.shiftId}`);
  correrPrimero();

  // La alerta "no ha iniciado su turno" nace sola (tarea cada 5 min) mientras se compiló la web.
  console.log('Esperando que nazca el aviso del turno sin llegada…');
  let conversacionSigueAbierta = false;
  const alerta = await esperarAPI('nace la alerta "Puesto sin guarda"', alertaAbierta, { timeout: 840000 });
  console.log(`  alerta #${alerta.case_no} (${alerta.severity}, ${alerta.source}: "${alerta.title}")`);
  // Motor nuevo (paso 3): un aviso nace SIN número de caso; lo recibe al pasar al administrador.
  if (alerta.case_no != null) throw new Error(`El aviso nació con número de caso #${alerta.case_no}; con el motor nuevo solo los casos llevan número`);

  await paso('1. Puesto sin guarda: UNA alerta roja, la ven los tres', todos, async () => {
    await ui.tap(adm, /Alertas/, { wait: 3000 });
    const a = await verRefrescando(adm, reFila);
    if (/#null/.test(a)) throw new Error('La pantalla muestra "#null" en un aviso sin número de caso');
    if (cuenta(a, reFilas) !== 1) throw new Error('El administrador ve la alerta repetida');
    // "Supervisor sin actividad" es otro hecho (el supervisor de prueba espera ~14 min sin tocar la app): no cuenta aquí.
    const abiertas = (await api.rest('admin', `alerts?site_id=eq.${api.SITE}&case_state=neq.closed&select=id,title`))
      .filter((x) => !/^Supervisor sin actividad/.test(x.title));
    if (abiertas.length !== 1) throw new Error(`Un hecho debe ser un solo caso, y hay ${abiertas.length} abiertos: ${abiertas.map((x) => x.title).join(' | ')}`);
    if (!/Roja|Por revisar|Sin responder/.test(a)) throw new Error('La alerta del administrador no se ve con su estado');
    await ui.tap(sup, /^Alertas/, { wait: 3000 });
    // El supervisor entró antes de que naciera el aviso: su lista se actualiza sola cada ~20 s, así que se le da
    // margen y, si no llega, se le recarga la página (el aviso ya existe en la base).
    const s = await verRefrescando(sup, reFila, { timeout: 70000 });
    if (cuenta(s, reFilas) !== 1) throw new Error('El supervisor ve la alerta repetida o no la ve');
    const m = await verRefrescando(mon, reFila);
    if (cuenta(m, reFilas) !== 1) throw new Error('Monitoreo ve la alerta repetida');
    // "A quién se avisó": el caso anota que al supervisor le sonó en su página abierta.
    if (webEscucha) {
      let visto = [];
      await esperarAPI('queda anotado que al supervisor le sonó en la página', async () => {
        visto = (await api.rpc('admin', 'alert_rings', { p_alert: alerta.id })) || [];
        return visto.some((x) => x.role === 'supervisor' && x.state === 'ok' && x.web === true) ? true : null;
      }, { timeout: 60000, cada: 3000 }).catch((e) => {
        throw new Error(`${e.message}. Lo anotado: ${JSON.stringify(visto.map((x) => [x.ring, x.role, x.state, x.web]))}`);
      });
    }
  });

  await paso('2. Supervisor toca "Voy a cubrir" con hora de llegada: queda "En camino" y deja de sonar', [sup], async () => {
    const antes = await api.rpc('supervisor', 'my_alert_counts', {});
    await abrirFila(sup);
    await ui.tap(sup, 'Voy a cubrir', { wait: 3000 });
    await ui.see(sup, /¿En cuántos minutos llega al sitio\?/);
    await escribir(sup, 'Simulacro automatico: el guarda no llego, voy yo');
    await ui.tap(sup, 'Guardar', { wait: 4000 });
    // La conversación de la alerta sigue abierta y lo dice, nazca del reloj que nazca (C28 de docs/disenos/quien-esta-en-el-puesto.md):
    // el mensaje abajo, y arriba la etiqueta "En camino".
    await verEnConversacion(sup, /va en camino a cubrir el puesto · llega a las [^.]*\. Motivo: Simulacro automatico/, /En camino/, { timeout: 30000 });
    conversacionSigueAbierta = true;
    // En la web no hay botón: la llegada se marca sola, y si el GPS falla se marca desde la app.
    await ui.see(sup, /La llegada se marca sola al entrar al sitio/);
    const a = await alertaAbierta();
    // Sigue siendo roja; lo que cambia es que alguien la lleva: el servidor la pinta amarilla y no le suena a nadie.
    if (a.attend_state !== 'en_camino' || a.alert_card.color !== 'amarillo' || a.alert_card.unattended !== false) {
      throw new Error(`En la base la alerta quedó ${a.attend_state}/${a.alert_card.color}/sin atender ${a.alert_card.unattended}, debía ser en_camino/amarillo/false`);
    }
    // Contrato v2: tomada ("Voy a cubrir") = en curso, ya no suma al número rojo del supervisor.
    const despues = await api.rpc('supervisor', 'my_alert_counts', {});
    if (!(despues.numero < antes.numero)) throw new Error(`El número del supervisor no bajó al tomar la alerta (${antes.numero} → ${despues.numero})`);
    if (!(despues.en_curso >= 1)) throw new Error('La alerta tomada no quedó contada como "en curso"');
  });

  // C28 (regla base 17). El mismo hecho, que el guarda del turno no llegó, abre la alerta por dos relojes: start_tick (late_start) o relief_tick
  // (relief, puesto nuevo). Por los dos trae al guarda del turno, así que hay conversación y la pantalla no se cierra al guardar.
  await paso('2b. C28 (regla base 17) "Puesto sin guarda" trae al guarda del turno, y tras guardar "Voy a cubrir" su conversación sigue abierta', [sup], async () => {
    if (!alerta.guard_id) throw new Error(`La alerta nació sin el guarda del turno (camino ${alerta.source})`);
    if (!conversacionSigueAbierta) throw new Error(`La conversación se cerró al guardar "Voy a cubrir" (camino ${alerta.source})`);
  });

  await paso('3. Administrador y monitoreo ven quién va y a qué hora llega', [adm, mon], async () => {
    // El administrador abre la alerta: arriba debe decir quién va y a qué hora llega.
    // (La fila compacta de su lista todavía no lo dice; ver informe: se mira dentro de la alerta.)
    // Primero se espera a que la fila ya diga "En camino" (si no, la hoja se abre con datos viejos).
    await verRefrescando(adm, /En camino: PRUEBA Supervisor/);
    await abrirFila(adm);
    // C38: quién va, hasta qué hora se le espera y qué pasa si no llega.
    await ui.see(adm, /PRUEBA Supervisor va en camino a cubrir el puesto · llega a las/);
    await ui.see(adm, /Si a esa hora no llegó, vuelve a sonar/);
    // Paso 3 del núcleo: el aviso no tiene número; "Abrir caso" se lo da a mano.
    await ui.tap(adm, /Abrir caso/, { wait: 3000 });
    const conNumero = await esperarAPI('"Abrir caso" le da número en la base', async () => {
      const x = await alertaAbierta();
      return x && x.case_no != null ? x : null;
    }, { timeout: 20000, cada: 2000 });
    // El expediente se recarga y muestra el número nuevo.
    await ui.see(adm, new RegExp(`Expediente #${conNumero.case_no}`), { timeout: 15000 });
    await cerrarHoja(adm);
    await verRefrescando(mon, /En curso[\s\S]*En camino: PRUEBA Supervisor · llega/);
  });

  // Mientras el reloj corre (5 min), se ve que el supervisor no pierde la alerta ni se duplica.
  // C38. Sube un paso (monitoreo), no de una vez al administrador: a él le suena si monitoreo tampoco la atiende.
  await paso('4. Vence la hora sin llegar: vuelve a sonar, sube a monitoreo y los tres ven que no llegó (misma alerta, sin duplicar)', [adm, sup, mon], async () => {
    const vencida = await esperarAPI('la alerta vuelve a sonar', async () => {
      const a = await alertaAbierta();
      return a && a.attend_state === 'tarde' && a.alert_card.unattended === true ? a : null;
    }, { timeout: 540000 });
    if (vencida.alert_card.color !== 'rojo' || vencida.alert_card.step !== 2 || vencida.case_state !== 'open') {
      throw new Error(`Al vencer quedó ${vencida.alert_card.color}, paso ${vencida.alert_card.step}, ${vencida.case_state}: debía ser rojo, paso 2 (monitoreo) y abierta`);
    }
    const todas = await api.rest('admin', `alerts?site_id=eq.${api.SITE}&case_state=neq.closed&select=id,title`);
    if (todas.length !== 1) throw new Error(`Había ${todas.length} alertas abiertas en el sitio; debía ser 1 (un hecho, un caso)`);
    await verEnConversacion(sup, /PRUEBA Supervisor iba a llegar a [^.]* y no llegó/, /PRUEBA Supervisor iba a cubrir y no llegó/, { timeout: 40000 });
    // Exige el caso con su número y que ya NO diga "En camino": con la tarjeta vieja no alcanza.
    const tarjeta = new RegExp(`#${vencida.case_no} · ${TITULO}`);
    await verRefrescando(adm, (t) => tarjeta.test(t) && /No llegó a la hora: PRUEBA Supervisor/.test(t) && !/En camino: PRUEBA Supervisor/.test(t));
    await abrirFila(adm);
    await ui.see(adm, /PRUEBA Supervisor iba a cubrir y no llegó/);
    await cerrarHoja(adm);
    await verRefrescando(mon, /No llegó a la hora: PRUEBA Supervisor/);
    if (/En camino: PRUEBA Supervisor · llega/.test(await ui.text(mon))) throw new Error('Monitoreo sigue viendo "En camino" aunque ya venció');
  });

  await paso('5. El supervisor entra al sitio y su llegada se marca sola (GPS): el administrador lo ve', [adm, sup, mon], async () => {
    await ubicar(sup, SITE_GEO);
    await verEnConversacion(sup, /Cubierto: PRUEBA Supervisor llegó al sitio/, /Cubierto: PRUEBA Supervisor ya está en el puesto/, { timeout: 90000 });
    // El administrador mira la lista de Alertas (no depende de qué tarjetas quepan en el Panel).
    await ui.tap(adm, /Alertas/, { wait: 2500, timeout: 5000 }).catch(() => {});
    await verRefrescando(adm, /Cubierto: PRUEBA Supervisor/);
    await abrirFila(adm);
    await ui.see(adm, /Cubierto: PRUEBA Supervisor ya está en el puesto/);
    await cerrarHoja(adm);
    await verRefrescando(mon, /Cubierto|En el sitio/);
  });

  // ---------- Fase B: el guarda llega tarde (un solo aviso; el supervisor lo marca "Visto") ----------
  await paso('6. Guarda llega 20 min tarde: el supervisor lo ve UNA vez, lo marca "Visto" y el administrador ve la tardanza', [sup, adm], async () => {
    await setup.reset();
    const empieza6 = Date.now() - 20 * 60e3;
    await setup.createShift(20);
    await api.rpc('guard', 'record_verification', {
      p_client_id: api.uuid(), p_site_id: api.SITE, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
      p_face_score: null, p_matched_guard_id: null, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng,
      p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date().toISOString(),
    });
    await irAInicio(sup);
    // Se refresca al supervisor: de Alertas a Inicio vuelve a leer los sitios.
    let t = '';
    for (let i = 0; i < 6 && !/Guarda llegó tarde/.test(t); i++) {
      await ui.tap(sup, /^Alertas/, { wait: 2000, timeout: 4000 }).catch(() => {});
      await ui.tap(sup, /^Inicio/, { wait: 3000, timeout: 4000 }).catch(() => {});
      t = await ui.see(sup, /PRUEBA Sitio B/, { timeout: 8000 }).catch(() => '');
    }
    // Tarjeta: nombre, palabra de estado (como la lista del admin) y el motivo.
    t = await ui.see(sup, /PRUEBA Sitio B\s+(?:Actuar ya|Revisar hoy|Revisar)\s+[^\n]*Guarda llegó tarde/, { timeout: 10000 });
    if (cuenta(t, /Guarda llegó tarde/g) !== 1) throw new Error('El supervisor ve la tardanza repetida');
    // La tarjeta ya viene abierta; si "Visto" no está a la vista se toca el sitio por si acaso.
    await ui.tap(sup, /^Visto/, { wait: 4000, timeout: 3000 }).catch(async () => {
      await ui.tapText(sup, /PRUEBA Sitio B/, { wait: 3000 });
      await ui.tap(sup, /^Visto/, { wait: 4000 });
    });
    // "Visto" se guarda y la tarjeta se vuelve a leer del servidor: se espera a que eso termine, sin plazo fijo corto.
    let despues = await ui.text(sup);
    for (let i = 0; i < 30 && /Guarda llegó tarde/.test(despues); i++) {
      await sup.page.waitForTimeout(1000);
      despues = await ui.text(sup);
    }
    if (/Guarda llegó tarde/.test(despues)) throw new Error('Después de "Visto" la tardanza sigue pidiendo atención al supervisor');
    await ui.tap(adm, /Turnos/, { wait: 3000 });
    // C16: entre las 00:00 y las 00:20 de Guatemala este turno empezó ayer; sigue en "Hoy y próximos", con sus dos días.
    await verRefrescando(adm, /E2E Guarda[^\n]*PRUEBA Sitio B\s+Tarde \d+ min/);
    if (diaGT(empieza6) !== diaGT(Date.now())) {
      await ui.see(adm, /Empezaron antes de hoy[\s\S]*E2E Guarda\s+[^\n]*→[^\n]*PRUEBA Sitio B/, { timeout: 10000 });
    }
  });

  // ---------- Fase C: pánico y "nadie responde" ----------
  // Los pasos 7 a 10 son C23 de docs/disenos/una-sola-pregunta-de-panicos.md: SOS, sirena, "Voy", llegada y cierre con los tres roles.
  const panico = api.uuid();
  await paso('7. Pánico del guarda: suena a supervisor y monitoreo al instante; el administrador lo ve en la franja roja', [sup, mon, adm], async () => {
    await irAInicio(sup);
    await api.rpc('guard', 'trigger_panic', { p_id: panico, p_site_id: api.SITE, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng });
    await ui.see(sup, /PÁNICO[\s\S]*E2E Guarda[\s\S]*PRUEBA Sitio B[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
    await ui.see(mon, /PÁNICO[\s\S]*E2E Guarda[\s\S]*PRUEBA Sitio B[\s\S]*ATENDIENDO/, { timeout: 45000 });
    // Al administrador todavía no le suena (le toca a los 2 min), pero ya lo ve en la franja roja fija de arriba.
    await ui.see(adm, /PÁNICO · Sin atender[\s\S]*E2E Guarda · PRUEBA Sitio B/, { timeout: 45000 });
  });

  await paso('8. Nadie responde: a los 2 minutos suena también al administrador', [adm, sup], async () => {
    // El pánico sube al administrador desde la base (reloj de cada minuto): ya no depende de una función de servidor.
    await esperarAPI('el pánico sube al administrador', async () => {
      const r = await api.rest('admin', `panic_events?id=eq.${panico}&select=id,escalated_at`);
      return r.length && r[0].escalated_at ? r[0] : null;
    }, { timeout: 240000, cada: 5000 });
    // La pantalla grande de alarma (con su botón), no solo la franja de arriba.
    await ui.see(adm, /PÁNICO[\s\S]*E2E Guarda[\s\S]*PRUEBA Sitio B[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
  });

  await paso('9. Alguien dice "voy en camino" pero NO llega: el pánico vuelve a sonar solo', [sup, mon], async () => {
    await api.rpc('supervisor', 'attend_panic', { p_id: panico });
    // El plazo es de 10 minutos y nadie lo corre desde fuera. En la base propia del chequeo se adelanta; en staging se espera entero.
    const db = process.env.E2E_DB_URL || '';
    const propia = /@(127\.0\.0\.1|localhost):/.test(db);
    if (propia) {
      require('child_process').execFileSync('psql', [db, '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', `update public.panic_events set help_eta = now() where id = '${panico}'`], { stdio: ['ignore', 'ignore', 'inherit'] });
    }
    await esperarAPI('el pánico se reabre', async () => {
      const r = await api.rest('admin', `panic_events?id=eq.${panico}&select=reopen_count,attended_at`);
      return r.length && r[0].reopen_count >= 1 && !r[0].attended_at ? r[0] : null;
    }, { timeout: propia ? 150000 : 780000, cada: propia ? 4000 : 10000 });
    await ui.see(sup, /PÁNICO[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
    await ui.see(mon, /PÁNICO[\s\S]*ATENDIENDO/, { timeout: 45000 });
  });

  await paso('10. Supervisor toca "Voy en camino" y luego "Llegué al sitio" (GPS): "La ayuda llegó" y se apaga', [sup, mon, adm], async () => {
    await ui.tap(sup, /VOY EN CAMINO/, { wait: 4000 });
    await ui.see(sup, /USTED VA EN CAMINO/);
    // Monitoreo lee quién va (franja roja fija de arriba).
    await ui.see(mon, /PÁNICO · PRUEBA Supervisor[^\n]*va en camino/, { timeout: 45000 });
    await ui.tap(sup, /LLEGUÉ AL SITIO/, { wait: 6000 });
    await ui.see(sup, /USTED YA LLEGÓ/, { timeout: 30000 });
    const r = await api.rest('admin', `panic_events?id=eq.${panico}&select=help_arrived_at`);
    if (!r[0] || !r[0].help_arrived_at) throw new Error('La llegada de la ayuda no quedó anotada en la base');
    await ui.tap(sup, /^OCULTAR/, { wait: 1500 }).catch(() => {});
    await ui.see(mon, /Hola, PRUEBA|Código de relevo/, { timeout: 20000 });
    // Paso 3 del núcleo: el pánico es caso desde que nace (lleva número) y lo cierra el administrador.
    const [pa] = await api.rest('admin', `alerts?source=eq.panic&source_id=eq.${panico}&select=id,case_no,case_state`);
    if (!pa || pa.case_no == null) throw new Error('El pánico no tiene número de caso');
    if (pa.case_state !== 'closed') {
      await api.rpc('admin', 'case_close', { p_alert_id: pa.id, p_outcome: 'justified', p_note: 'Simulacro automatico: la ayuda llego, caso cerrado por el administrador' });
      const [c] = await api.rest('admin', `alerts?id=eq.${pa.id}&select=case_state`);
      if (!c || c.case_state !== 'closed') throw new Error('El administrador no pudo cerrar el caso del pánico');
    }
  });

  // Quien tenía el pánico a la vista lee que se cerró, y se queda hasta que toque ENTENDIDO.
  async function leeElCierre(per, captura) {
    await ui.see(per, /PÁNICO CERRADO A LAS/, { timeout: 60000 });
    if (captura) await ui.screenshot(per, captura);
    await ui.tap(per, /^ENTENDIDO/, { wait: 1500 });
    if (/PÁNICO CERRADO A LAS/.test(await ui.text(per))) throw new Error(`ENTENDIDO no quitó el cierre en ${per.role}`);
  }
  // Espera a que `per` deje de tener el pánico a la vista antes de cerrarlo: así no hay a quién decirle del cierre.
  const yaNoLoTiene = (per) => esperarAPI(`el pánico se quita en ${per.role}`, async () => !/VOY EN CAMINO|ATENDIENDO|AYUDA EN CAMINO|LA AYUDA LLEGÓ|USTED VA EN CAMINO|USTED YA LLEGÓ/.test(await ui.text(per)), { timeout: 60000, cada: 3000 });
  async function sinCierrePorLeer(...personas) {
    for (const per of personas) if (/PÁNICO CERRADO A LAS/.test(await ui.text(per))) throw new Error(`A ${per.role} se le dijo del cierre y ya no tenía el pánico a la vista`);
  }

  // La pantalla de pánico no encierra a nadie (2026-12-12): tiene salida y se va sola al confirmar la falsa alarma.
  await paso('10b. Pánico con "fue un error": la alarma tiene salida y el supervisor confirma la falsa alarma', [sup, mon], async () => {
    const p2 = api.uuid();
    await api.rpc('guard', 'trigger_panic', { p_id: p2, p_site_id: api.SITE, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng });
    await ui.see(sup, /PÁNICO[\s\S]*VER CASO Y MÁS OPCIONES/, { timeout: 45000 });
    await ui.tap(sup, /VER CASO Y MÁS OPCIONES/, { wait: 3500 });
    await ui.see(sup, /PÁNICO ACTIVO/, { timeout: 15000 }); // la alarma quedó reducida a la pastilla roja
    await irAInicio(sup);
    // Volver (tocar la pastilla) trae la pantalla grande; se reintenta por si la animación de volver del caso aún corre.
    let grande = false;
    for (let i = 0; i < 3 && !grande; i++) {
      // La pastilla no tiene nodo propio de accesibilidad (cae dentro de uno de pantalla completa): se toca como un dedo, por su posición (arriba al centro).
      const vp = sup.page.viewportSize() || { width: 1100 };
      await sup.page.mouse.click(vp.width / 2, 26);
      await sup.page.waitForTimeout(2500);
      grande = await ui.see(sup, /PÁNICO[\s\S]*VER CASO Y MÁS OPCIONES/, { timeout: 8000 }).then(() => true, () => false);
    }
    if (!grande) {
      // Diagnóstico: dónde está el nodo de la pastilla y qué elemento queda encima en su centro.
      const info = await sup.page.evaluate(() => {
        const n = [...document.querySelectorAll('flt-semantics')].find((e) => /PÁNICO ACTIVO/.test(e.getAttribute('aria-label') || ''));
        if (!n) return 'sin nodo';
        const r = n.getBoundingClientRect();
        const top = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
        return JSON.stringify({ x: r.x, y: r.y, w: r.width, h: r.height, encima: top && (top.tagName + ' ' + (top.getAttribute('aria-label') || '')) });
      });
      await ui.screenshot(sup, '10b-pastilla-no-vuelve');
      throw new Error('Al tocar la pastilla roja no volvió la alarma grande. ' + info);
    }
    // El guarda dice "fue un error": la alerta NO se cierra sola, pero el supervisor ya tiene cómo confirmarlo.
    await api.rpc('guard', 'panic_guard_cancel', { p_id: p2 });
    await ui.see(sup, /LLAMÉ Y ES FALSA ALARMA/, { timeout: 60000 });
    await ui.tap(sup, /LLAMÉ Y ES FALSA ALARMA/, { wait: 3000 });
    await ui.see(sup, /Falsa alarma confirmada/);
    await escribir(sup, 'Simulacro automatico: hable con el guarda, fue un error');
    await ui.tap(sup, 'Guardar', { wait: 4000 });
    const r = await esperarAPI('el pánico se cierra', async () => {
      const x = await api.rest('admin', `panic_events?id=eq.${p2}&select=closed_at`);
      return x.length && x[0].closed_at ? x[0] : null;
    }, { timeout: 30000, cada: 2000 });
    if (!r) throw new Error('El pánico no se cerró al confirmar la falsa alarma');
    // La alarma se va sola. A monitoreo, que la tenía en grande, le dice que se cerró; al supervisor, que la cerró, no.
    for (const per of [sup, mon]) {
      await esperarAPI(`la alarma desaparece en ${per.role}`, async () => !/PÁNICO ACTIVO|VER CASO Y MÁS OPCIONES|LLAMÉ Y ES FALSA|ATENDIENDO/.test(await ui.text(per)), { timeout: 60000, cada: 3000 });
    }
    await leeElCierre(mon, '10b-cerrado-monitoreo');
    if (/PÁNICO CERRADO/.test(await ui.text(sup))) throw new Error('Al supervisor se le avisó del cierre que acababa de hacer');
    // Al administrador le suena solo si el paso tardó más de 2 minutos: no se sabe de antemano.
    await ui.tap(adm, /^ENTENDIDO/, { wait: 1500, timeout: 3000 }).catch(() => {});
  });

  // SOS en ruta (contrato en docs/alertas-y-panico.md, S1 a S8): el pánico del supervisor y del administrador va por la
  // persona, no por un sitio. Quien pide auxilio no es su propia ayuda ni cierra su caso (22 dic 2026).
  await paso('10c. SOS en ruta del supervisor: suena ya a monitoreo y al administrador con su nombre y "En ruta"; "Llegué" vale junto a donde está AHORA', [sup, mon, adm], async () => {
    const p3 = api.uuid();
    await irAInicio(sup);
    await irAInicio(adm);
    await api.rpc('supervisor', 'panic_route', { p_id: p3, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng, p_accuracy_m: 10, p_pos_at: new Date().toISOString() });
    await ui.see(mon, /SOS DEL SUPERVISOR[\s\S]*PRUEBA Supervisor[\s\S]*En ruta[\s\S]*ATENDIENDO/, { timeout: 45000 });
    // Al administrador le suena en la primera ola (no a los 2 min como el del guarda).
    await ui.see(adm, /SOS DEL SUPERVISOR[\s\S]*PRUEBA Supervisor[\s\S]*En ruta[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
    await ui.see(adm, /Ubicación de PRUEBA · [\s\S]*precisión 10 m/, { timeout: 20000 });
    // Él lo ve en la franja fija de arriba (sabe que salió), nunca como alarma para atender. Su pantalla vuelve a leer
    // cada 20 s: se esperan dos vueltas antes de mirar.
    await ui.see(sup, /PÁNICO · Sin atender[\s\S]*PRUEBA Supervisor · En ruta/, { timeout: 45000 });
    await sup.page.waitForTimeout(45000);
    const pantalla = await ui.text(sup);
    if (/VOY EN CAMINO|VER CASO Y MÁS OPCIONES/.test(pantalla)) {
      const e = new Error('Al supervisor le salió la alarma de su propio pánico, con botón para atenderlo');
      e.screen = pantalla;
      throw e;
    }
    // Y si lo intenta por otro camino (teléfono viejo, doble toque), el servidor no lo acepta.
    const rechazo = await api.rpc('supervisor', 'attend_panic', { p_id: p3 }).then(() => null, (e) => e);
    if (!rechazo || !/lo envió usted/.test(String(rechazo.message))) {
      throw new Error('El servidor aceptó que el supervisor atendiera su propio pánico' + (rechazo ? ': ' + rechazo.message : ''));
    }
    const [fila] = await api.rest('admin', `panic_events?id=eq.${p3}&select=attended_at,site_id`);
    if (!fila || fila.attended_at) throw new Error('El pánico del supervisor quedó atendido por él mismo');
    if (fila.site_id) throw new Error('El SOS del supervisor quedó amarrado a un sitio');
    // Se movió 1 km: su teléfono manda la posición nueva. La llegada se mide contra esa, no contra donde apretó.
    const lejos = { lat: SITE_GEO.lat + 0.01, lng: SITE_GEO.lng };
    const pos = await api.rpc('supervisor', 'panic_position', { p_id: p3, p_lat: lejos.lat, p_lng: lejos.lng, p_accuracy_m: 15, p_at: new Date().toISOString() });
    if (!pos || pos.open !== true || pos.stored !== true) throw new Error('La posición nueva del supervisor no quedó guardada: ' + JSON.stringify(pos));
    await api.rpc('admin', 'attend_panic', { p_id: p3 });
    await yaNoLoTiene(mon);
    const viejo = await api.rpc('admin', 'panic_arrive', { p_id: p3, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng });
    if (!viejo || viejo.ok !== false) throw new Error('Se aceptó "Llegué" donde el supervisor apretó, a 1 km de donde está ahora');
    const junto = await api.rpc('admin', 'panic_arrive', { p_id: p3, p_lat: lejos.lat, p_lng: lejos.lng });
    if (!junto || junto.ok !== true) throw new Error('No se aceptó "Llegué" junto a la posición más reciente del supervisor: ' + JSON.stringify(junto));
    // Llegó la ayuda: su teléfono deja de mandar la posición.
    const fin = await api.rpc('supervisor', 'panic_position', { p_id: p3, p_lat: lejos.lat, p_lng: lejos.lng, p_accuracy_m: 15, p_at: new Date().toISOString() });
    if (!fin || fin.open !== false) throw new Error('Con la ayuda ya en el lugar, el servidor sigue pidiendo la posición');
    const [pa] = await api.rest('admin', `alerts?source=eq.panic&source_id=eq.${p3}&select=id`);
    if (!pa) throw new Error('El pánico del supervisor no tiene caso');
    // Quien lo envió tampoco cierra su caso (Isaac, 2026-12-22): lo da por terminado otra persona.
    const noCierra = await api.rpc('supervisor', 'case_close', { p_alert_id: pa.id, p_outcome: 'justified', p_note: 'Simulacro automatico: intento de cerrar el caso propio' }).then(() => null, (e) => e);
    if (!noCierra || !/lo envió usted/.test(String(noCierra.message))) {
      throw new Error('El servidor dejó que el supervisor cerrara el caso de su propio pánico' + (noCierra ? ': ' + noCierra.message : ''));
    }
    await api.rpc('admin', 'case_close', { p_alert_id: pa.id, p_outcome: 'justified', p_note: 'Simulacro automatico: SOS del supervisor, caso cerrado por el administrador' });
    const cerrado = await esperarAPI('el pánico del supervisor se cierra', async () => {
      const x = await api.rest('admin', `panic_events?id=eq.${p3}&select=closed_at`);
      return x.length && x[0].closed_at ? x[0] : null;
    }, { timeout: 30000, cada: 2000 });
    if (!cerrado) throw new Error('El pánico del supervisor no se cerró al cerrar su caso');
    for (const per of [sup, mon, adm]) {
      await esperarAPI(`la alarma desaparece en ${per.role}`, async () => !/PÁNICO · |SOS DEL|VOY EN CAMINO|ATENDIENDO|AYUDA EN CAMINO|LA AYUDA LLEGÓ|USTED VA EN CAMINO|USTED YA LLEGÓ/.test(await ui.text(per)), { timeout: 60000, cada: 3000 });
    }
    await sinCierrePorLeer(sup, mon, adm);
  });

  // El administrador tiene el mismo SOS (Isaac, 2026-12-23). La empresa de prueba tiene UN administrador: es el dueño
  // y cierra su propio caso, y queda escrito. Con otro administrador activo lo cierra ese otro (supabase/tests/sos_en_ruta.sql).
  await paso('10d. SOS en ruta del administrador: suena ya al supervisor y a monitoreo; el único administrador cierra su caso y queda anotado', [adm, sup, mon], async () => {
    const admins = await api.rest('admin', `profiles?role=eq.company_admin&active=eq.true&select=id`);
    if (admins.length !== 1) throw new Error(`El simulacro espera un solo administrador en la empresa de prueba y hay ${admins.length}`);
    const p4 = api.uuid();
    await irAInicio(sup);
    await irAInicio(adm);
    // El botón está en la pantalla del administrador (en la web ancha, arriba de la barra lateral).
    await ui.see(adm, /SOS/, { timeout: 20000 });
    await api.rpc('admin', 'panic_route', { p_id: p4, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng, p_accuracy_m: 10, p_pos_at: new Date().toISOString() });
    await ui.see(sup, /SOS DEL ADMINISTRADOR[\s\S]*En ruta[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
    await ui.see(mon, /SOS DEL ADMINISTRADOR[\s\S]*En ruta[\s\S]*ATENDIENDO/, { timeout: 45000 });
    const propio = await api.rpc('admin', 'attend_panic', { p_id: p4 }).then(() => null, (e) => e);
    if (!propio || !/lo envió usted/.test(String(propio.message))) throw new Error('El servidor aceptó que el administrador atendiera su propio pánico');
    await api.rpc('supervisor', 'attend_panic', { p_id: p4 });
    const llego = await api.rpc('supervisor', 'panic_arrive', { p_id: p4, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng });
    if (!llego || llego.ok !== true) throw new Error('El supervisor no pudo marcar "Llegué" junto al administrador: ' + JSON.stringify(llego));
    for (const per of [sup, mon]) await yaNoLoTiene(per);
    const [pa] = await api.rest('admin', `alerts?source=eq.panic&source_id=eq.${p4}&select=id`);
    if (!pa) throw new Error('El pánico del administrador no tiene caso');
    await api.rpc('admin', 'case_close', { p_alert_id: pa.id, p_outcome: 'justified', p_note: 'Simulacro automatico: SOS del administrador, lo cierra el unico administrador' });
    const cerrado = await esperarAPI('el pánico del administrador se cierra', async () => {
      const x = await api.rest('admin', `panic_events?id=eq.${p4}&select=closed_at`);
      return x.length && x[0].closed_at ? x[0] : null;
    }, { timeout: 30000, cada: 2000 });
    if (!cerrado) throw new Error('El único administrador no pudo cerrar el caso de su propio pánico');
    const notas = await api.rest('admin', `alert_messages?alert_id=eq.${pa.id}&select=body`);
    if (!notas.some((n) => /cerrado por quien lo envió \(único administrador/.test(String(n.body)))) {
      throw new Error('El caso no dice que lo cerró quien lo envió (único administrador)');
    }
    for (const per of [sup, mon, adm]) {
      await esperarAPI(`la alarma desaparece en ${per.role}`, async () => !/PÁNICO · |SOS DEL|VOY EN CAMINO|ATENDIENDO|AYUDA EN CAMINO|LA AYUDA LLEGÓ|USTED VA EN CAMINO|USTED YA LLEGÓ/.test(await ui.text(per)), { timeout: 60000, cada: 3000 });
    }
    await sinCierrePorLeer(sup, mon, adm);
  });

  // Guarda que no está trabajando y no tiene ningún sitio (24 dic): antes su pánico se RECHAZABA. Ahora se acepta, va
  // por la persona y primero es de monitoreo (docs/alertas-y-panico.md, N4 a N8).
  await paso('10e. Guarda sin sitio y fuera de turno aprieta SOS: se acepta, suena a monitoreo como "pidió ayuda, no está de turno" y al supervisor no le suena', [mon, sup, adm], async () => {
    await setup.reset(); // sin turnos en curso: con turno, su pánico sería el del sitio del turno
    const [g] = await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id');
    const antes = await api.rest('admin', `guard_sites?guard_id=eq.${g.id}&active=eq.true&select=site_id,post_id`);
    const p5 = api.uuid();
    try {
      // Con un puesto en la mano no se le puede quitar el sitio (N1): si quedó alguno de otra prueba, se cierra primero.
      for (const a of antes) {
        const v = await api.rpc('admin', 'duty_close_preview', { p_site: a.site_id, p_guard: g.id });
        if (v) await api.rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Limpieza automatica del simulacro' });
      }
      await api.rpc('admin', 'set_guard_sites', { p_guard: g.id, p_items: [] });
      await irAInicio(sup);
      // Su teléfono todavía recuerda el sitio anterior: lo manda, y el servidor no lo toma.
      await api.rpc('guard', 'trigger_panic', { p_id: p5, p_site_id: api.SITE, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng });
      const [fila] = await api.rest('admin', `panic_events?id=eq.${p5}&select=site_id,sender_role,supervisors_at,escalated_at`);
      if (!fila) throw new Error('El pánico de un guarda sin sitio no quedó guardado');
      if (fila.site_id) throw new Error('El pánico de un guarda sin sitio quedó amarrado a un sitio');
      await ui.see(mon, /PIDIÓ AYUDA[\s\S]*E2E Guarda[\s\S]*No está de turno[\s\S]*ATENDIENDO/, { timeout: 45000 });
      await ui.screenshot(mon, '10e-pidio-ayuda-monitoreo');
      // El supervisor lo ve en la franja fija de arriba, pero no le suena ni le sale la alarma: primero es de monitoreo.
      await ui.see(sup, /PÁNICO · Sin atender[\s\S]*E2E Guarda · No está de turno/, { timeout: 45000 });
      await sup.page.waitForTimeout(45000);
      const pantalla = await ui.text(sup);
      if (/VOY EN CAMINO|VER CASO Y MÁS OPCIONES/.test(pantalla)) {
        const e = new Error('Al supervisor le salió la alarma del SOS de un guarda fuera de turno habiendo alguien de monitoreo conectado');
        e.screen = pantalla;
        throw e;
      }
      await ui.screenshot(sup, '10e-pidio-ayuda-supervisor-solo-franja');
      const [ahora] = await api.rest('admin', `panic_events?id=eq.${p5}&select=supervisors_at,escalated_at`);
      if (ahora.supervisors_at || ahora.escalated_at) throw new Error('Con monitoreo mirando, el SOS les sonó a los supervisores o a la administración antes de los 5 minutos: ' + JSON.stringify(ahora));
      // Monitoreo lo atiende y la administración cierra el caso.
      await api.rpc('monitoreo', 'attend_panic', { p_id: p5 });
      const [pa] = await api.rest('admin', `alerts?source=eq.panic&source_id=eq.${p5}&select=id,detail`);
      if (!pa) throw new Error('El SOS del guarda sin sitio no tiene caso');
      if (!/pidió ayuda, no está de turno/.test(String(pa.detail))) throw new Error('El caso no dice que el guarda no está de turno: ' + pa.detail);
      await api.rpc('admin', 'case_close', { p_alert_id: pa.id, p_outcome: 'justified', p_note: 'Simulacro automatico: SOS de un guarda fuera de turno' });
      for (const per of [sup, mon, adm]) {
        await esperarAPI(`la alarma desaparece en ${per.role}`, async () => !/PÁNICO · |PIDIÓ AYUDA|VOY EN CAMINO|ATENDIENDO|AYUDA EN CAMINO|LA AYUDA LLEGÓ|USTED VA EN CAMINO|USTED YA LLEGÓ/.test(await ui.text(per)), { timeout: 60000, cada: 3000 });
      }
      await leeElCierre(mon); // lo atendía
      await sinCierrePorLeer(sup);
    } finally {
      await api.rpc('admin', 'set_guard_sites', { p_guard: g.id, p_items: antes.map((a) => ({ site_id: a.site_id, post_id: a.post_id })) });
    }
  });

  // ---------- Lista de Sitios y mapa (diseño 2026-12-12) ----------
  await paso('11. Administrador: lista de Sitios en tarjetas y Mapa con resumen y "Compartir ubicación"', [adm], async () => {
    await irAInicio(adm);
    await ui.tap(adm, /^Sitios/, { wait: 3000 });
    await ui.see(adm, /PRUEBA Sitio B/, { timeout: 30000 });
    await ui.see(adm, /Ordenar por/);
    await ui.see(adm, /puestos con guarda/);
    // Los accesos de arriba (catálogo, visitas, fotos de documentos) viven en el menú "Más".
    await ui.tap(adm, /^Más opciones/, { wait: 1500 });
    await ui.see(adm, /Fotos de documentos/);
    await ui.screenshot(adm, '11a-menu-mas-sitios-admin');
    await adm.page.keyboard.press('Escape');
    await adm.page.waitForTimeout(800);
    await ui.tap(adm, /^Mapa$/, { wait: 3000 });
    await ui.see(adm, /Mapa de sitios/);
    await ui.see(adm, /Abrir sitio/);
    await ui.see(adm, /Compartir ubicación/);
    await ui.screenshot(adm, '11b-mapa-de-sitios-admin');
    await ui.tap(adm, /^Atrás/, { wait: 1500 }).catch(() => {});
  });

  // ---------- Pedir foto a un guarda elegido (diseño 2026-12-12) ----------
  await paso('12. Administrador: ficha del sitio → "Pedir foto" abre la ventana con guarda, qué fotografiar y tiempo', [adm], async () => {
    await irAInicio(adm);
    await ui.tap(adm, /^Sitios/, { wait: 3000 });
    await ui.tapText(adm, /PRUEBA Sitio B/, { wait: 4000 });
    const hay = await ui.see(adm, /Pedir foto/, { timeout: 15000 }).then(() => true).catch(() => false);
    if (!hay) {
      const m = await api.rest('admin', 'company_modules?module=eq.fotos&select=enabled');
      if (m[0] && m[0].enabled) throw new Error('El módulo de fotos está encendido y no aparece "Pedir foto" en la ficha');
      console.log('   módulo de fotos apagado en la empresa de prueba: "Pedir foto" no se muestra (correcto)');
      return;
    }
    // La función de la base llega con la migración de este mismo PR, que se aplica AL FUSIONAR:
    // antes de eso el simulacro (que usa la base real) no puede abrir la ventana.
    const lista = await api.rpc('admin', 'photo_request_form', { p_site: api.SITE }).then(() => true).catch((e) => {
      if (e && (e.status === 404 || /PGRST202/.test(String(e.message)))) return false;
      throw e;
    });
    if (!lista) {
      return { noProbado: 'la migración de este PR se aplica al fusionar; la ventana se prueba con capturas reales después de fusionar' };
    }
    await ui.tap(adm, /^Pedir foto$/, { wait: 3000 });
    await ui.see(adm, /Pedir foto al guarda/);
    await ui.see(adm, /¿A cuál guarda\?/);
    await ui.see(adm, /Qué debe fotografiar/);
    await ui.see(adm, /Tiempo para responder/);
    await ui.screenshot(adm, '12-pedir-foto-admin');
    await ui.tap(adm, /^Cancelar$/, { wait: 1000 });
  });

  // ---------- Cerrar desde la web el turno abandonado (contrato de turnos, R15) ----------
  await paso('13. El guarda se va sin entregar: el administrador cierra su turno con motivo y sale "Puesto sin guarda"', [adm], async () => {
    const SITIO = 'PRUEBA Turno abandonado';
    const guardId = (await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
    // La función llega con la migración de este PR: en staging, antes de fusionar, todavía no existe.
    const hay = await api.rpc('admin', 'duty_close_preview', { p_site: api.SITE, p_guard: guardId }).then(() => true).catch((e) => {
      if (e && (e.status === 404 || /PGRST202/.test(String(e.message)))) return false;
      throw e;
    });
    if (!hay) return { noProbado: 'la migración de este PR se aplica al fusionar; se prueba en el simulacro siguiente' };
    await setup.reset();
    // Sitio propio con un puesto (el Sitio B no tiene puestos): se crea una vez y se apaga al final.
    const previo = await api.rest('admin', `sites?company_id=eq.${api.COMPANY}&name=eq.${encodeURIComponent(SITIO)}&select=id`);
    const sitio = previo[0] ? previo[0].id : await api.rpc('admin', 'save_site', {
      p_site_id: null, p_submit: false,
      p_payload: {
        name: SITIO, lat: SITE_GEO.lat, lng: SITE_GEO.lng, radius_m: 300, address: 'Sitio de prueba automática (no es real)',
        posts: [{ name: 'E2E Portón', cover_from: '06:00', shift_hours: 12, guards_required: 1 }],
      },
    });
    await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: true } });
    const puesto = (await api.rest('admin', `site_posts?site_id=eq.${sitio}&active=eq.true&select=id`))[0];
    await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [{ guard_id: guardId, post_id: puesto.id }] });
    try {
      await setup.leToca(sitio, puesto.id);
      await api.rpc('guard', 'record_verification', {
        p_client_id: api.uuid(), p_site_id: sitio, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
        p_face_score: null, p_matched_guard_id: null, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng,
        p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date().toISOString(),
      });
      await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: puesto.id, p_kind: 'reception', p_items: [] });
      await ui.recargar(adm);
      await irAInicio(adm);
      await ui.tap(adm, /^Sitios/, { wait: 3000 });
      await ui.tapText(adm, /PRUEBA Turno abandonado/, { wait: 4000 });
      await ui.tap(adm, /^Cerrar turno$/, { wait: 2500 });
      await ui.see(adm, /¿Cerrar el turno de /);
      await ui.see(adm, /El puesto queda sin guarda/);
      await ui.screenshot(adm, '13a-cerrar-turno-admin');
      await ui.tap(adm, /^Se fue sin entregar$/, { wait: 800 });
      await ui.tap(adm, /^Cerrar turno$/, { wait: 4000 });
      // El guarda ya no figura de turno, la alerta roja existe una vez y el teléfono del guarda se entera.
      const rojas = await api.rest('admin', `alerts?site_id=eq.${sitio}&case_state=neq.closed&title=like.*Puesto%20sin%20guarda*&select=severity,detail`);
      if (rojas.length !== 1 || rojas[0].severity !== 'red') throw new Error(`Se esperaba UNA alerta roja "Puesto sin guarda" y hay ${JSON.stringify(rojas)}`);
      const aviso = await api.rpc('guard', 'guard_duty_ended', {});
      if (!aviso || aviso.post_id !== puesto.id) throw new Error('El teléfono del guarda no se entera de que cerraron su turno');
      await ui.recargar(adm);
      await irAInicio(adm);
      // Con alertas abiertas el botón se lee "1 Alertas": sin ancla al principio, como en los demás pasos.
      await ui.tap(adm, /Alertas/, { wait: 2500 });
      await verRefrescando(adm, /Puesto sin guarda/);
      await ui.screenshot(adm, '13b-puesto-sin-guarda-admin');
    } finally {
      // Si el paso falló antes de cerrar el turno: con el puesto en la mano no se le quita el sitio ni se apaga (N1).
      const v = await api.rpc('admin', 'duty_close_preview', { p_site: sitio, p_guard: guardId });
      if (v) await api.rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Limpieza automatica del simulacro' });
      await setup.reset();
      await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [] });
      await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: false } });
    }
  });

  // ---------- "Voy a cubrir" va por puesto (contrato de turnos, R15) ----------
  await paso('14. Dos puestos solos: el supervisor va a uno y el otro sigue en rojo; al irse, los tres roles leen el mismo puesto sin guarda', [sup, adm, mon], async () => {
    const SITIO = 'PRUEBA Dos puestos';
    const [guardId, supId] = await Promise.all(['username=eq.e2eguarda', 'full_name=eq.PRUEBA%20Supervisor'].map(
      async (q) => (await api.rest('admin', `profiles?company_id=eq.${api.COMPANY}&${q}&select=id`))[0].id));
    await setup.reset();
    const previo = await api.rest('admin', `sites?company_id=eq.${api.COMPANY}&name=eq.${encodeURIComponent(SITIO)}&select=id`);
    const sitio = previo[0] ? previo[0].id : await api.rpc('admin', 'save_site', {
      p_site_id: null, p_submit: false,
      p_payload: {
        name: SITIO, lat: SITE_GEO.lat, lng: SITE_GEO.lng, radius_m: 300, address: 'Sitio de prueba automática (no es real)',
        posts: ['E2E Garita', 'E2E Patio'].map((name) => ({ name, cover_from: '06:00', shift_hours: 12, guards_required: 1 })),
      },
    });
    await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: true } });
    const puestos = await api.rest('admin', `site_posts?site_id=eq.${sitio}&active=eq.true&select=id,name`);
    await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [{ guard_id: guardId, post_id: puestos[0].id }] });
    await api.rpc('admin', 'set_site_supervisors', { p_site: sitio, p_supervisor_ids: [supId] });
    try {
      await setup.leToca(sitio, puestos[0].id);
      await api.rpc('guard', 'record_verification', {
        p_client_id: api.uuid(), p_site_id: sitio, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
        p_face_score: null, p_matched_guard_id: null, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng,
        p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date().toISOString(),
      });
      for (const p of puestos) {
        if (p !== puestos[0]) await setup.leToca(sitio, p.id);
        await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: p.id, p_kind: 'reception', p_items: [] });
        const v = await api.rpc('admin', 'duty_close_preview', { p_site: sitio, p_guard: guardId });
        await api.rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Simulacro automatico: se fue sin entregar' });
      }
      const abiertas = () => api.rest('admin', `alerts?site_id=eq.${sitio}&case_state=neq.closed&title=eq.Puesto%20sin%20guarda&select=post_id,attend_state,alert_card`);
      const antes = await abiertas();
      if (antes.length !== 2 || antes.some((a) => a.alert_card.color !== 'rojo')) throw new Error(`Se esperaban DOS rojas, una por puesto, y hay ${JSON.stringify(antes)}`);
      await ui.recargar(sup);
      await irAInicio(sup);
      await ui.tap(sup, /Alertas/, { wait: 2500 });
      // Con dos puestos solos, cada fila dice cuál es (sin eso el supervisor no sabe qué abrir).
      await verRefrescando(sup, (t) => /Puesto sin guarda · E2E Garita/.test(t) && /Puesto sin guarda · E2E Patio/.test(t));
      await ui.tapText(sup, /Puesto sin guarda/, { wait: 4000 });
      await ubicar(sup, LEJOS); // va en camino: todavía no está en el sitio
      await ui.tap(sup, 'Voy a cubrir', { wait: 3000 });
      // La ventana dice a qué puesto va: tiene que ser el de la alerta que tocó, y el otro no se toca.
      const elegido = (await ui.see(sup, /Cubrir E2E (Garita|Patio)/)).match(/Cubrir (E2E (?:Garita|Patio))/)[1];
      await ui.screenshot(sup, '14a-cubrir-un-puesto');
      await escribir(sup, 'Simulacro automatico: voy a ese puesto');
      await ui.tap(sup, 'Guardar', { wait: 4000 });
      await ui.see(sup, /va en camino a cubrir el puesto · llega a las/);
      const va = puestos.find((p) => p.name === elegido).id;
      const despues = await abiertas();
      const bien = despues.length === 2 && despues.every((a) => (a.post_id === va
        ? a.attend_state === 'en_camino' && a.alert_card.unattended === false : a.attend_state === null && a.alert_card.unattended === true));
      if (!bien) throw new Error(`Va a ${elegido}: solo ese puesto debía quedar en camino, y quedó ${JSON.stringify(despues)}`);
      // Un guarda recibe ese puesto: el supervisor queda libre (su turno de cobertura se cancela solo) y el otro sigue en rojo.
      await setup.leToca(sitio, va);
      await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: va, p_kind: 'reception', p_items: [] });
      const cubriendo = await api.rest('admin', `shifts?site_id=eq.${sitio}&guard_id=eq.${supId}&cancelled=eq.false&select=id`);
      if (cubriendo.length) throw new Error(`Un guarda recibió ${elegido} y el supervisor no quedó libre`);
      const otra = (await abiertas()).find((a) => a.post_id !== va);
      if (!otra || otra.alert_card.color !== 'rojo') throw new Error(`Un guarda recibió ${elegido} y la alerta del otro puesto dejó de estar en rojo`);
      // R17: el supervisor cubre el otro. Al llegar cuenta como el guarda de ese puesto; "Me voy" lo deja libre.
      const nombre = puestos.find((p) => p.id !== va).name;
      await api.rpc('supervisor', 'site_cover_open', {
        p_site: sitio, p_covered_by: null, p_until: new Date(Date.now() + 4 * 3600e3).toISOString(),
        p_note: 'Simulacro automatico: cubro el otro puesto', p_eta: null, p_post: otra.post_id,
      });
      await ui.recargar(sup);
      await irAInicio(sup);
      await ui.see(sup, /Va a cubrir PRUEBA Dos puestos/, { timeout: 30000 });
      await ubicar(sup, SITE_GEO); // entra al sitio: nadie toca nada
      await ui.see(sup, new RegExp(`Está cubriendo ${nombre}`), { timeout: 90000 });
      await ui.screenshot(sup, '14b-supervisor-cuenta-como-guarda');
      if ((await abiertas()).some((a) => a.post_id === otra.post_id && a.alert_card.color === 'rojo')) throw new Error(`El supervisor está en ${nombre} y su alerta sigue en rojo`);
      await ui.tap(sup, 'Me voy', { wait: 1500 });
      await ui.see(sup, /El relevo no ha llegado: el puesto queda sin nadie/);
      await ui.screenshot(sup, '14c-me-voy');
      await ui.tap(sup, 'Me voy', { wait: 2000 }); // con la ventana abierta, el de la franja queda detrás
      await ui.see(sup, new RegExp(`Ya no cubre ${nombre}`), { timeout: 20000 });
      const activas = await api.rpc('supervisor', 'my_cover_active', {});
      if (activas.length) throw new Error(`Tocó "Me voy" y el servidor dice que sigue cubriendo: ${JSON.stringify(activas)}`);
      // Falla 85 (C20 de docs/disenos/estado-del-puesto.md): la administración cierra la alerta y el puesto sigue solo. La base le
      // contesta lo mismo a los tres, y las tres pantallas lo dicen: ninguna queda "Todo en orden" ni deduce otra cosa.
      for (const a of await api.rest('admin', `alerts?site_id=eq.${sitio}&case_state=neq.closed&select=id`)) {
        await api.rpc('admin', 'case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Simulacro automatico: cerrada con el puesto solo' });
      }
      const estados = [];
      for (const rol of ['supervisor', 'monitoreo', 'admin']) {
        const l = (await api.rpc(rol, 'post_states', {})).filter((x) => x.site_id === sitio).map((x) => `${x.post}: ${x.state}, desde ${x.since}`).sort();
        estados.push(l.join(' | '));
      }
      if (new Set(estados).size !== 1 || !estados[0].includes(`${nombre}: empty`) || !estados[0].includes(`${elegido}: occupied`)) {
        throw new Error(`Los tres roles deben leer ${nombre} sin guarda y ${elegido} con guarda, y leen ${JSON.stringify(estados)}`);
      }
      for (const p of [sup, mon, adm]) {
        await ui.recargar(p);
        if (p !== mon) await irAInicio(p);
        if (p === adm) await ui.tap(adm, /^Sitios/, { wait: 3000 });
        await ui.see(p, new RegExp(`${SITIO}[\\s\\S]*${nombre} sin guarda`), { timeout: 45000 });
        await ui.screenshot(p, `14d-puesto-solo-${p.role}`);
      }
    } finally {
      const v = await api.rpc('admin', 'duty_close_preview', { p_site: sitio, p_guard: guardId });
      if (v) await api.rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Limpieza automatica del simulacro' });
      await setup.reset();
      await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [] });
      await api.rpc('admin', 'set_site_supervisors', { p_site: sitio, p_supervisor_ids: [] });
      await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: false } });
    }
  });

  // ---------- Turno doble (contrato de turnos, R16) ----------
  await paso('15. El guarda encadena dos turnos en el mismo puesto: confirma con un toque y el administrador ve "Turno doble"', [adm], async () => {
    const SITIO = 'PRUEBA Turno doble';
    const guardId = (await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
    await setup.reset();
    const previo = await api.rest('admin', `sites?company_id=eq.${api.COMPANY}&name=eq.${encodeURIComponent(SITIO)}&select=id`);
    const sitio = previo[0] ? previo[0].id : await api.rpc('admin', 'save_site', {
      p_site_id: null, p_submit: false,
      p_payload: {
        name: SITIO, lat: SITE_GEO.lat, lng: SITE_GEO.lng, radius_m: 300, address: 'Sitio de prueba automática (no es real)',
        posts: [{ name: 'E2E Doble', cover_from: '06:00', shift_hours: 12, guards_required: 1 }],
      },
    });
    await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: true } });
    const puesto = (await api.rest('admin', `site_posts?site_id=eq.${sitio}&active=eq.true&select=id`))[0];
    await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [{ guard_id: guardId, post_id: puesto.id }] });
    const inicia = (cuando) => api.rpc('guard', 'record_verification', {
      p_client_id: api.uuid(), p_site_id: sitio, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
      p_face_score: null, p_matched_guard_id: null, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng,
      p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date(cuando).toISOString(),
    });
    const turnos = [];
    try {
      // El primero termina en 40 s; ahí mismo empieza el segundo. Ningún turno dura menos de una hora: el primero empezó hace casi una,
      // con dos horas de tolerancia, para que quien entra ahora no cuente como tarde.
      const corte = Date.now() + 40e3;
      for (const [de, a] of [[corte - 3600e3, corte], [corte, corte + 6 * 3600e3]]) {
        turnos.push((await api.rest('admin', 'shifts', { method: 'POST', body: {
          company_id: api.COMPANY, site_id: sitio, post_id: puesto.id, guard_id: guardId,
          starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString(), notes: 'E2E simulacro', grace_minutes: 120,
        } }))[0].id);
      }
      await inicia(Date.now());
      await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: puesto.id, p_kind: 'reception', p_items: [] });
      const pide = await api.rpc('guard', 'guard_context', {});
      if (!(pide.stay || []).some((x) => x.shift_id === turnos[1])) throw new Error(`La app del guarda no sabe que sigue con otro turno: ${JSON.stringify(pide.stay)}`);
      await api.sleep(Math.max(0, corte - Date.now()) + 2000);
      await inicia(Date.now()); // lo que manda "Sigo en el puesto"
      const fila = (await api.rest('admin', `shift_log?shift_id=eq.${turnos[1]}&select=status,late_minutes,double_shift`))[0];
      if (!fila.double_shift || fila.late_minutes) throw new Error(`Se esperaba turno doble sin tardanza y hay ${JSON.stringify(fila)}`);
      const alertas = await api.rest('admin', `alerts?site_id=eq.${sitio}&case_state=neq.closed&source=in.(late_start,relief)&select=title,severity`);
      if (alertas.length) throw new Error(`El guarda siguió en su puesto y salió una alerta: ${JSON.stringify(alertas)}`);
      await ui.recargar(adm);
      await ui.tap(adm, /Turnos/, { wait: 3000 });
      await verRefrescando(adm, /Turno doble/);
      await ui.screenshot(adm, '15a-turno-doble-admin');
    } finally {
      for (const id of turnos) await api.rest('admin', `shifts?id=eq.${id}`, { method: 'PATCH', body: { cancelled: true } });
      const v = await api.rpc('admin', 'duty_close_preview', { p_site: sitio, p_guard: guardId });
      if (v) await api.rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Limpieza automatica del simulacro' });
      await setup.reset();
      await api.rpc('admin', 'set_site_guards', { p_site: sitio, p_items: [] });
      await api.rest('admin', `sites?id=eq.${sitio}`, { method: 'PATCH', body: { active: false } });
    }
  });

  // ---------- La falta la decide solo la administración (regla base 36; C26 de docs/disenos/quien-decide-la-falta.md) ----------
  await paso('16. El supervisor reporta una posible falta; el guarda da su versión; el administrador la lee, decide y queda en el historial del guarda', [sup, adm], async () => {
    await setup.reset();
    const { shiftId } = await setup.createShift();
    correrPrimero();
    const nacida = await esperarAPI('nace la alerta "Puesto sin guarda" del turno nuevo', alertaAbierta, { timeout: 420000 });
    const leer = async () => (await api.rest('admin', `alerts?id=eq.${nacida.id}&select=case_state,case_outcome,review_pending,resolved_name,closed_name,alert_card`))[0];
    const misFaltas = async () => ((await api.rpc('guard', 'guard_faults', {})) || []).filter((f) => f.alert_id === nacida.id);
    if ((await misFaltas()).length) throw new Error(`La falta del turno ${shiftId} ya estaba en el historial del guarda antes de decidirse`);

    await ui.recargar(sup);
    await irAInicio(sup);
    await ui.tap(sup, /^Alertas/, { wait: 3000 });
    await verRefrescando(sup, reFila);
    await abrirFila(sup);
    await ui.tap(sup, /^(Reportar lo que vi|Cerrar el caso con resultado)/, { wait: 2500 });
    // Quien no decide no puede escoger "Falta del guarda": lo suyo es un reporte.
    const hoja = await ui.see(sup, /Posible falta[\s\S]*La reporta usted y decide la administración/);
    if (/Falta del guarda/.test(hoja)) throw Object.assign(new Error('Al supervisor se le ofrece decidir "Falta del guarda"'), { screen: hoja });
    await ui.tap(sup, /^Posible falta/, { wait: 1000 });
    if (!/Ausencia \(no llegó al puesto\)/.test(await ui.text(sup))) {
      await ui.tap(sup, /Tipo de falta/, { wait: 1000 });
      await ui.tap(sup, /^Ausencia/, { wait: 1000 });
    }
    await escribir(sup, 'Simulacro automatico: no se presento');
    await ui.screenshot(sup, '16a-reporta-supervisor');
    await ui.tap(sup, /^Reportar$/, { wait: 3000 });
    const r = await esperarAPI('el reporte queda por decidir', async () => { const x = await leer(); return x && x.review_pending ? x : null; }, { timeout: 30000, cada: 2000 });
    if (r.case_state === 'closed' || r.case_outcome || r.closed_name) throw new Error(`El supervisor decidió la falta: ${JSON.stringify(r)}`);
    if (!r.alert_card.fault.pending || !r.alert_card.fault.decides) throw new Error(`La tarjeta del administrador no dice que le toca decidir: ${JSON.stringify(r.alert_card.fault)}`);
    // El guarda ve lo que le reportaron, sin el nombre, y da su versión antes de que se decida.
    const mia = await misFaltas();
    if (mia.length !== 1 || !mia[0].pending || mia[0].status !== 'review' || !JSON.stringify(mia[0].reports).includes('no se presento')) throw new Error(`El guarda no ve por decidir lo que le reportaron: ${JSON.stringify(mia)}`);
    if (/PRUEBA Supervisor/.test(JSON.stringify(mia))) throw new Error('Al guarda se le dice quién lo reportó');
    await api.rpc('guard', 'fault_reply', { p_alert_id: nacida.id, p_body: 'Simulacro automatico: no paso el bus', p_id: api.uuid() });

    await ui.recargar(adm);
    await irAInicio(adm);
    await ui.tap(adm, /Alertas/, { wait: 3000 });
    await verRefrescando(adm, /Por decidir falta \(\d+\)/);
    await ui.screenshot(adm, '16b-por-decidir-admin');
    await abrirFila(adm);
    await ui.see(adm, /PRUEBA Supervisor reportó a las [^\n]*posible falta, ausencia/);
    await ui.see(adm, /dice \([^)]*\): "Simulacro automatico: no paso el bus"/);
    await ui.screenshot(adm, '16c-version-del-guarda-admin');
    await ui.tap(adm, /^Confirmar falta o justificar/, { wait: 2500 });
    await ui.see(adm, /Falta del guarda/);
    await escribir(adm, 'Simulacro automatico: falta confirmada');
    await ui.tap(adm, /^Guardar$/, { wait: 3000 });
    const c = await esperarAPI('el administrador confirma la falta', async () => { const x = await leer(); return x && x.case_state === 'closed' ? x : null; }, { timeout: 30000, cada: 2000 });
    if (c.case_outcome !== 'fault' || !/PRUEBA Supervisor/.test(c.resolved_name || '')) throw new Error(`Quedó ${JSON.stringify(c)}: debía ser falta, reportada por el supervisor y decidida por el administrador`);
    const fin = await misFaltas();
    if (fin.length !== 1 || fin[0].pending || fin[0].status !== 'active') throw new Error(`La falta confirmada no quedó una vez en el historial del guarda: ${JSON.stringify(fin)}`);
  });

  // ---------- Limpieza: nada queda colgado en la empresa de prueba ----------
  await paso('Limpieza: casos cerrados con nota y turnos cancelados', [], async () => {
    const r = await setup.reset();
    await api.rpc('admin', 'set_cover_arrival_minutes', { p_minutes: 45 });
    console.log('  ', JSON.stringify(r));
  });

  await ui.close();

  // ---------- Informe ----------
  const fallas = resultados.filter((r) => !r.ok);
  const lineas = [
    '## Simulacro automático',
    '',
    fallas.length ? `**FALLÓ: ${fallas.length} de ${resultados.length} pasos no se vieron como debían.**`
      : resultados.some((r) => r.noProbado) ? `**Sin fallas, pero ${resultados.filter((r) => r.noProbado).length} paso(s) NO PROBADO(S): ver abajo.**`
      : `**Todo se vio como debía: ${resultados.length} pasos.**`,
    '',
    ...resultados.map((r) => `- ${r.noProbado ? '⚠️ NO PROBADO:' : r.ok ? '✅' : '❌'} ${r.nombre}${r.noProbado ? `\n  - ${r.noProbado}` : ''}${r.ok ? '' : `\n  - ${r.error}${r.pantalla ? `\n  - Pantalla en ese momento: ${r.pantalla}` : ''}`}`),
    '',
    'Consultas esperando respuesta en cada página (abandonada = más de 25 s, la app ya no la espera):',
    ...enVuelo.resumen().map((x) => `- ${x}`),
    '',
    'Las capturas de cada paso están en el archivo "simulacro-capturas" de esta corrida (se borra en 1 día).',
  ];
  fs.writeFileSync(path.join(__dirname, 'informe.md'), lineas.join('\n'));
  console.log('\n' + lineas.join('\n'));
  process.exit(fallas.length ? 1 : 0);
})().catch(async (e) => {
  console.error('El simulacro se cayó:', e.message);
  fs.writeFileSync(path.join(__dirname, 'informe.md'), `## Simulacro automático\n\n**Se cayó antes de terminar:** ${e.message}\n`);
  try { await setup.reset(); await api.rpc('admin', 'set_cover_arrival_minutes', { p_minutes: 45 }); } catch {}
  process.exit(1);
});
