// Prepara "PRUEBA Sitio A" (empresa de PRUEBA, puesto "Garita principal") para las pruebas Maestro del guarda:
// asigna al guarda de prueba `e2eguarda` (sin quitar a los demás), limpia lo que dejó una corrida anterior
// y le carga un turno de hoy. Se puede correr las veces que haga falta.
// Reusa las ayudas del simulacro web (e2e/api.js): la contraseña viene del secreto E2E_PASSWORD.
const { rest, rpc, COMPANY } = require('../e2e/api');
const { reset } = require('../e2e/setup');

// Cada pánico de una corrida anterior deja un "informe del guarda pendiente" que la app abre solo y tapa el inicio.
// Se cierran como "prueba / falsa alarma", igual que lo haría el guarda con su botón.
async function cerrarInformesPendientes() {
  const guarda = (await rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
  const desde = new Date(Date.now() - 36 * 3600e3).toISOString();
  const panicos = await rest('admin', `panic_events?sender_id=eq.${guarda}&site_id=not.is.null&created_at=gt.${desde}&select=id,site_id`);
  const hechos = await rest('admin', `incident_reports?panic_event_id=in.(${panicos.map((p) => p.id).join(',') || '00000000-0000-0000-0000-000000000000'})&select=panic_event_id`);
  const ya = new Set(hechos.map((h) => h.panic_event_id));
  let n = 0;
  for (const p of panicos.filter((x) => !ya.has(x.id))) {
    await rpc('guard', 'submit_incident_report', {
      p_id: require('crypto').randomUUID(), p_site_id: p.site_id, p_panic_id: p.id,
      p_data: { what: 'Fue una prueba o se presionó sin querer (falsa alarma).', injured: false, shots: false },
      p_happened_at: new Date().toISOString(),
    });
    n++;
  }
  return n;
}

// El guarda entrega el puesto (como con su botón "Entregar puesto") para que la próxima prueba empiece sin puesto recibido.
async function entregarPuesto(guarda) {
  const puestos = await rest('admin', `site_posts?site_id=eq.${SITIO_A}&active=eq.true&select=id`);
  for (const p of puestos) {
    try {
      await rpc('guard', 'record_handover', {
        p_client_id: require('crypto').randomUUID(), p_post_id: p.id, p_kind: 'delivery', p_items: [], p_note: null,
        p_device_id: null, p_shift_id: null, p_orders_seen: false, p_lat: null, p_lng: null,
        p_happened_at: new Date().toISOString(),
      });
    } catch (e) { console.log('entrega de puesto:', e.message.slice(0, 160)); }
  }
}

async function cancelarTurnos(guarda) {
  const viejos = await rest('admin', `shifts?site_id=eq.${SITIO_A}&guard_id=eq.${guarda}&cancelled=eq.false&ends_at=gt.${new Date(Date.now() - 864e5).toISOString()}&select=id`);
  for (const s of viejos) await rest('admin', `shifts?id=eq.${s.id}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } });
}

async function guardasDeA(quitar) {
  const actuales = await rest('admin', `guard_sites?site_id=eq.${SITIO_A}&active=eq.true&select=guard_id,post_id`);
  return actuales.filter((g) => g.guard_id !== quitar).map((g) => ({ guard_id: g.guard_id, post_id: g.post_id }));
}

const SITIO_A = 'b7ceab2d-c350-43a2-ac98-d08eaa755104'; // "PRUEBA Sitio A", empresa "PRUEBA Claude (borrar)"

(async () => {
  const guarda = (await rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
  if (process.argv[2] === 'salir') {
    // Al terminar: el guarda de prueba queda como estaba (sin turno ni puesto en el Sitio A) para no estorbar al simulacro.
    console.log('informes cerrados', await cerrarInformesPendientes());
    await entregarPuesto(guarda);
    await cancelarTurnos(guarda);
    await rpc('admin', 'set_site_guards', { p_site: SITIO_A, p_items: await guardasDeA(guarda) });
    console.log('guarda fuera del Sitio A');
    return;
  }
  console.log('limpieza', JSON.stringify(await reset()));
  console.log('informes cerrados', await cerrarInformesPendientes());
  // Primero se asigna (si no, el servidor no deja entregar), luego entrega el puesto y se cancelan turnos viejos.
  const items = await guardasDeA(guarda);
  items.push({ guard_id: guarda, post_id: null });
  await rpc('admin', 'set_site_guards', { p_site: SITIO_A, p_items: items });
  await entregarPuesto(guarda);
  await cancelarTurnos(guarda);
  const ahora = Date.now();
  const t = await rest('admin', 'shifts', { method: 'POST', body: { company_id: COMPANY, site_id: SITIO_A, guard_id: guarda,
    starts_at: new Date(ahora - 10 * 60e3).toISOString(), ends_at: new Date(ahora + 7 * 3600e3).toISOString(), notes: 'Maestro' } });
  console.log('turno', t[0].id);
})().catch((e) => { console.error(e.message); process.exit(1); });
