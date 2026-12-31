// SOLO STAGING (e2e/api.js se niega con la real). Dos webs y un teléfono piden a la vez lo mismo que en la real la noche del 30 dic
// 2026, y en medio un guarda activa el SOS. Dice cuánto tardó cada cosa. Uso: node ci/ajustes-base/carga.js <etiqueta>
// Un SOS que no entra o que monitoreo no ve se cuenta y se sigue: hay que poder comparar también con la base atorada. Con EXIGE=1
// eso es falla. La cantidad de pedidos por minuto es la de esa noche (de 110 a 150), llegando todos juntos cada 15 s.
const api = require('../../e2e/api');
const GEO = { lat: 14.6407, lng: -90.5133 };
const hace = (h) => encodeURIComponent(new Date(Date.now() - h * 3600e3).toISOString());
const VUELTAS = 8, CADA = 15000;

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
  const t = { pedidos: [], sos: [], ve: [] }; let malos = 0, sosMalos = 0; 
  // Lo que haya quedado abierto de otra corrida haría distinta la carga.
  const cerrar = async () => {
    for (const a of await api.rest('admin', 'alerts?source=eq.panic&case_state=neq.closed&select=id,source_id')) {
      await api.rpc('supervisor', 'attend_panic', { p_id: a.source_id }).catch(() => {}); // ya atendido: contesta con error
      await api.rpc('admin', 'case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de carga automatica: caso cerrado' });
    }
  };
  await cerrar();
  const mide = async (f) => { const t0 = Date.now(); try { await f(); } catch (e) { malos++; if (malos <= 5) console.log('  falló:', String(e.message).slice(0, 160)); } t.pedidos.push(Date.now() - t0); };
  const sos = async () => {
    const id = api.uuid(), s0 = Date.now();
    try {
      await api.rpc('guard', 'trigger_panic', { p_id: id, p_site_id: api.SITE, p_lat: GEO.lat, p_lng: GEO.lng });
      t.sos.push(Date.now() - s0);
      if (!(await api.rest('monitoreo', `panic_events?id=eq.${id}&select=id`)).length) throw new Error('monitoreo no ve el SOS');
      t.ve.push(Date.now() - s0);
      await api.rpc('supervisor', 'attend_panic', { p_id: id });
    } catch (e) { sosMalos++; console.log(`  SOS con falla a los ${Date.now() - s0} ms:`, String(e.message).slice(0, 160)); }
  };
  for (let v = 0; v < VUELTAS; v++) {
    const t0 = Date.now(), todo = pantallas().map(mide);
    if (v % 2 === 1) { await api.sleep(150); todo.push(sos()); } // 150 ms después: con la fila de pedidos ya formada
    await Promise.all(todo);
    await api.sleep(Math.max(0, CADA - (Date.now() - t0)));
  }
  await cerrar();
  console.log(`${process.argv[2] || 'carga'} | pedidos: ${que(t.pedidos)}, fallaron ${malos}, SOS con falla ${sosMalos}\n${process.argv[2] || 'carga'} | SOS guardado: ${que(t.sos)}\n${process.argv[2] || 'carga'} | SOS visto por monitoreo: ${que(t.ve)}`);
  if (process.env.EXIGE && sosMalos) throw new Error(`${sosMalos} SOS con falla`);
})().catch((e) => { console.error('::error::' + e.message); process.exit(1); });
