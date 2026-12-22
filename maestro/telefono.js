// Lo que ve la administración mientras se le hacen cosas de verdad al teléfono emulado (GPS, ahorro de batería, modo avión,
// turno cerrado). Cada orden espera el resultado en la base y falla si no llega a tiempo. Uso: node maestro/telefono.js <orden>
const fs = require('fs');
const { rest, rpc, sleep } = require('../e2e/api');
const SITIO_A = 'b7ceab2d-c350-43a2-ac98-d08eaa755104'; // "PRUEBA Sitio A"
const MEMORIA = '/tmp/telefono.json'; // alertas ya vistas en esta corrida
const vistas = () => { try { return JSON.parse(fs.readFileSync(MEMORIA, 'utf8')); } catch { return []; } };

async function esperar(que, fn, max) {
  const t0 = Date.now();
  while (Date.now() - t0 < max * 1000) {
    const r = await fn().catch((e) => { if (e.status >= 500) return null; throw e; });
    if (r) return [r, Math.round((Date.now() - t0) / 1000)];
    await sleep(3000);
  }
  throw new Error(`en ${max} s no pasó: ${que}`);
}
const alertas = () => rest('admin', `alerts?site_id=eq.${SITIO_A}&order=created_at.desc&limit=20&select=id,title,guard_id,severity,case_no,case_state,reviewed_at,resolved_at,created_at,alert_return_card`);
// Lo que se cierra solo queda revisado (reviewed_at) sin pasar por "caso cerrado".
const abierta = async (titulo) => (await alertas()).find((a) => a.title === titulo && a.case_state !== 'closed' && !a.reviewed_at && !a.resolved_at);
const guarda = async () => (await rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;

const ordenes = {
  async 'latido'() { // el servicio del teléfono ya reporta
    const g = await guarda();
    const [, s] = await esperar('latido del teléfono', async () => {
      const f = (await rpc('admin', 'site_guard_presence', { p_site: SITIO_A })).find((x) => x.guard_id === g);
      return f && Date.now() - new Date(f.seen_at) < 60e3;
    }, 240);
    return `latido reciente a los ${s} s`;
  },
  async 'sin-ubicacion'() {
    const [a, s] = await esperar('nace "Guarda sin ubicación"', () => abierta('Guarda sin ubicación'), 90);
    return `"${a.title}" a los ${s} s`;
  },
  async 'con-ubicacion'() {
    const [, s] = await esperar('se cierra "Guarda sin ubicación"', async () => !(await abierta('Guarda sin ubicación')), 240).catch(async (e) => {
      // Sin esto no se sabe si el teléfono no avisó, el reloj no la cerró o ya la tenía una persona.
      const a = await abierta('Guarda sin ubicación');
      const g = (await rpc('admin', 'site_guard_presence', { p_site: SITIO_A })).find((x) => x.guard_id === a.guard_id);
      const x = (await rest('admin', `alerts?id=eq.${a.id}&select=created_at,severity,case_state,escalated_at,escalated_auto,cause_ended_at,detail`))[0];
      const m = await rest('admin', `alert_messages?alert_id=eq.${a.id}&order=created_at&select=created_at,body`);
      throw new Error(`${e.message}\n   alerta: ${JSON.stringify(x)}\n   teléfono: ${JSON.stringify(g)}\n   registro: ${JSON.stringify(m)}`);
    });
    return `cerrada a los ${s} s`;
  },
  async 'ahorro'() {
    const g = await guarda();
    const [, s] = await esperar('la ficha dice "ahorro de batería encendido"', async () => {
      const f = (await rpc('admin', 'site_guard_presence', { p_site: SITIO_A })).find((x) => x.guard_id === g);
      return f && f.missing.includes('ahorro de batería encendido');
    }, 60);
    return `a los ${s} s`;
  },
  async 'sin-senal'() { // vale también para el segundo corte: ignora las alertas de cortes anteriores
    const [a, s] = await esperar('nace "Sin señales del guarda"', async () => {
      const x = await abierta('Sin señales del guarda');
      return x && !vistas().includes(x.id) && x;
    }, 600);
    fs.writeFileSync(MEMORIA, JSON.stringify([...vistas(), a.id]));
    return `a los ${s} s de cortar`;
  },
  async 'corte-a-mano'() { // el teléfono dijo por qué se calló
    const [a] = await esperar('el teléfono registra el modo avión', async () => {
      const x = (await alertas()).find((y) => y.id === vistas().slice(-1)[0]);
      return x && x.alert_return_card && x.alert_return_card.phone && x.alert_return_card.phone.reason && x;
    }, 300);
    const p = a.alert_return_card.phone;
    if (p.reason !== 'modo_avion') throw new Error(`el teléfono registró "${p.reason}" y era modo avión`);
    return `${p.label}, de ${p.from} a ${p.to}`;
  },
  async 'no-coincide'() {
    const [a] = await esperar('veredicto', async () => {
      const x = (await alertas()).find((y) => y.id === vistas().slice(-1)[0]);
      return x.alert_return_card.guard && x;
    }, 90);
    const c = a.alert_return_card;
    if (c.state !== 'revisar' || !c.by_hand || a.case_state === 'closed') throw new Error(`quedó ${c.state}, ${a.case_state}`);
    return `caso #${a.case_no}: el guarda dijo "${c.guard.label}", el teléfono "${c.phone.label}"`;
  },
  async 'cerrar-caso'() {
    await rpc('admin', 'case_close', { p_alert_id: vistas().slice(-1)[0], p_outcome: 'justified', p_note: 'Prueba Maestro' });
    return 'cerrado por el administrador';
  },
  async 'cerrar-turno'() {
    const v = await rpc('admin', 'duty_close_preview', { p_site: SITIO_A, p_guard: await guarda() });
    if (!v) throw new Error('el guarda no figura con el puesto');
    const r = await rpc('admin', 'duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba Maestro: se fue sin entregar' });
    if (!r.closed) throw new Error('no se cerró');
    return `cerrado (${v.post})`;
  },
};
const orden = process.argv[2];
if (!ordenes[orden]) { console.error('Órdenes:', Object.keys(ordenes).join(', ')); process.exit(2); }
ordenes[orden]().then((r) => console.log(`✅ ${orden}: ${r}`)).catch((e) => { console.log(`❌ ${orden}: ${e.message}`); process.exit(1); });
