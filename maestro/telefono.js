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
const alertas = () => rest('admin', `alerts?site_id=eq.${SITIO_A}&order=created_at.desc&limit=20&select=id,title,severity,case_no,case_state,cause_ended_at,reviewed_at,resolved_at,created_at,alert_return_card`);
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
    // Aquí ningún supervisor tiene la app ni la web abiertas, así que la alerta sube al administrador al nacer y desde ahí
    // solo la cierra una persona (private.alert_needs_person). Lo que el teléfono tiene que lograr es "ya volvió".
    const [a, s] = await esperar('la alerta dice que la ubicación volvió', async () => {
      const x = (await alertas()).find((y) => y.title === 'Guarda sin ubicación');
      return x && x.cause_ended_at && x;
    }, 240);
    if (a.case_state !== 'escalated' && !a.reviewed_at) throw new Error('volvió y ni se cerró sola ni la tiene el administrador');
    return `volvió a los ${s} s; ${a.reviewed_at ? 'se cerró sola' : 'espera al administrador, porque ya le había subido'}`;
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
