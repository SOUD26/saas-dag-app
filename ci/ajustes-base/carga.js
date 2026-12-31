// SOLO STAGING (e2e/api.js se niega con la real). Dos webs y un teléfono piden a la vez lo mismo que en la real la noche del 30 dic
// 2026, y en medio un guarda activa el SOS. Dice cuánto tardó cada cosa. Uso: node ci/ajustes-base/carga.js <etiqueta>
// Falla si un SOS no entra, o si a la web no le aparece. Los tiempos se comparan entre dos corridas; no frenan.
const api = require('../../e2e/api');
const GEO = { lat: 14.6407, lng: -90.5133 };
const hace = (h) => encodeURIComponent(new Date(Date.now() - h * 3600e3).toISOString());
const VUELTAS = 12, CADA = 6000;

const alertas = () => `alerts?select=id,site_id,source,severity,title,created_at,case_state,alert_card,alert_motor_estado,alert_return_card&or=(created_at.gte.${hace(168)},reviewed_at.is.null)&order=created_at.desc&limit=1000`;
const panicos = () => [`panic_events?select=*,sites(name)&attended_at=is.null&created_at=gt.${hace(12)}&order=created_at.desc`,
  'panic_events?select=*,sites(name)&closed_at=is.null&order=created_at.desc&limit=20', `panic_events?select=*,sites(name)&closed_at=is.null&created_at=gt.${hace(12)}`];
const leer = (rol, p) => () => api.rest(rol, p);
const fn = (rol, f) => () => api.rpc(rol, f);
const pantallas = () => [
  ...['admin', 'monitoreo'].flatMap((r) => [leer(r, alertas()), ...panicos().map((p) => leer(r, p)), ...['supervisor_overview', 'alert_unread', 'sites_attention', 'post_states', 'novelty_counts'].map((f) => fn(r, f))]),
  fn('monitoreo', 'supervisors_status'), leer('supervisor', alertas()), ...panicos().map((p) => leer('supervisor', p)),
  ...['supervisor_overview', 'alert_unread', 'sites_attention', 'my_cover_off', 'my_cover_pending', 'my_cover_active'].map((f) => fn('supervisor', f)),
];
const que = (l) => { const s = [...l].sort((a, b) => a - b), p = (q) => Math.round(s[Math.min(s.length - 1, Math.floor(s.length * q))] || 0); return `mediana ${p(0.5)} ms, 95 % ${p(0.95)} ms, peor ${p(1)} ms (${s.length})`; };

(async () => {
  for (const r of ['admin', 'monitoreo', 'supervisor', 'guard']) await api.as(r);
  const t = { pedidos: [], sos: [], ve: [] }; let malos = 0; const abiertos = [];
  const mide = async (f) => { const t0 = Date.now(); try { await f(); t.pedidos.push(Date.now() - t0); } catch (e) { malos++; if (malos <= 5) console.log('  falló:', String(e.message).slice(0, 160)); } };
  try {
    for (let v = 0; v < VUELTAS; v++) {
      const t0 = Date.now(), todo = pantallas().map(mide);
      if (v % 3 === 1) { // el SOS sale 150 ms después: con la fila de pedidos ya formada
        await api.sleep(150);
        const id = api.uuid(), s0 = Date.now();
        abiertos.push(id);
        await api.rpc('guard', 'trigger_panic', { p_id: id, p_site_id: api.SITE, p_lat: GEO.lat, p_lng: GEO.lng });
        t.sos.push(Date.now() - s0);
        if (!(await api.rest('monitoreo', `panic_events?id=eq.${id}&select=id`)).length) throw new Error('monitoreo no ve el SOS');
        t.ve.push(Date.now() - s0);
        await api.rpc('supervisor', 'attend_panic', { p_id: id });
      }
      await Promise.all(todo);
      await api.sleep(Math.max(0, CADA - (Date.now() - t0)));
    }
  } finally {
    for (const id of abiertos) {
      const [a] = await api.rest('admin', `alerts?source=eq.panic&source_id=eq.${id}&select=id`);
      if (a) await api.rpc('admin', 'case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de carga automatica: caso cerrado' });
    }
  }
  console.log(`${process.argv[2] || 'carga'} | pedidos: ${que(t.pedidos)}, fallaron ${malos}\n${process.argv[2] || 'carga'} | SOS guardado: ${que(t.sos)}\n${process.argv[2] || 'carga'} | SOS visto por monitoreo: ${que(t.ve)}`);
})().catch((e) => { console.error('::error::' + e.message); process.exit(1); });
