// Prepara "PRUEBA Sitio A" (empresa de PRUEBA, puesto "Garita principal") para las pruebas Maestro del guarda:
// asigna al guarda de prueba `e2eguarda` (sin quitar a los demás), limpia lo que dejó una corrida anterior
// y le carga un turno de hoy. Se puede correr las veces que haga falta.
// Reusa las ayudas del simulacro web (e2e/api.js): la contraseña viene del secreto E2E_PASSWORD.
const { rest, rpc, COMPANY } = require('../e2e/api');
const { reset } = require('../e2e/setup');

const SITIO_A = 'b7ceab2d-c350-43a2-ac98-d08eaa755104'; // "PRUEBA Sitio A", empresa "PRUEBA Claude (borrar)"

(async () => {
  console.log('limpieza', JSON.stringify(await reset()));
  const guarda = (await rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
  const actuales = await rest('admin', `guard_sites?site_id=eq.${SITIO_A}&active=eq.true&select=guard_id,post_id`);
  const items = actuales.filter((g) => g.guard_id !== guarda).map((g) => ({ guard_id: g.guard_id, post_id: g.post_id }));
  items.push({ guard_id: guarda, post_id: null });
  await rpc('admin', 'set_site_guards', { p_site: SITIO_A, p_items: items });
  const viejos = await rest('admin', `shifts?site_id=eq.${SITIO_A}&guard_id=eq.${guarda}&cancelled=eq.false&ends_at=gt.${new Date(Date.now() - 864e5).toISOString()}&select=id`);
  for (const s of viejos) await rest('admin', `shifts?id=eq.${s.id}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } });
  const ahora = Date.now();
  const t = await rest('admin', 'shifts', { method: 'POST', body: { company_id: COMPANY, site_id: SITIO_A, guard_id: guarda,
    starts_at: new Date(ahora - 10 * 60e3).toISOString(), ends_at: new Date(ahora + 7 * 3600e3).toISOString(), notes: 'Maestro' } });
  console.log('turno', t[0].id);
})().catch((e) => { console.error(e.message); process.exit(1); });
