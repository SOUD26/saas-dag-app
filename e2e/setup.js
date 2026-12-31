// Prepara el escenario en "PRUEBA Sitio B" (empresa de prueba): limpia lo que dejó una corrida anterior
// (turnos cancelados, avisos cerrados con nota). El turno que ya empezó sin que el guarda llegue lo carga el
// simulacro (createShift) cuando las páginas ya escuchan: el aviso nace solo (tarea programada cada 5 min).
const { as, rpc, rest, COMPANY, SITE, uuid } = require('./api');

// Un pánico sin "Llegué al sitio" sigue sonando y reabriéndose para todos: una corrida que se cayó a medias
// lo deja así y tapa las pantallas de las siguientes. Se cierra marcando la llegada (GPS del sitio).
async function cerrarPanicos() {
  const sup = await as('supervisor');
  const abiertos = await rest('supervisor', `panic_events?site_id=eq.${SITE}&help_arrived_at=is.null&select=id,attended_at`);
  for (const p of abiertos) {
    for (let i = 0; i < 2; i++) {
      try { await rpc('supervisor', 'panic_arrive', { p_id: p.id, p_lat: 14.6407, p_lng: -90.5133 }); break; }
      catch (e) {
        if (i === 0) { try { await rpc('supervisor', 'attend_panic', { p_id: p.id }); } catch {} }
        else console.log('no se pudo cerrar el pánico', p.id, e.message.slice(0, 100));
      }
    }
  }
  return abiertos.length;
}

// Cierra TODO caso abierto de la empresa de prueba, también los ya resueltos que esperan decisión ("Por decidir falta"):
// con el motor nuevo de alertas esos casos viejos (p. ej. los que deja Maestro en el Sitio A) se cuentan y se muestran
// en monitoreo y administrador, y ensucian lo que el simulacro espera ver.
async function reset() {
  const panicos = await cerrarPanicos();
  const adm = await as('admin');
  const open = await rest('admin', `alerts?company_id=eq.${COMPANY}&case_state=neq.closed&select=id,title,case_state`);
  for (const a of open) {
    for (let i = 0; i < 3; i++) {
      try { await rpc('admin', 'case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Limpieza automática del simulacro' }); break; }
      catch (e) { if (i === 2) console.log('no se pudo resolver', a.id, e.message.slice(0, 120)); else await new Promise((r) => setTimeout(r, 3000)); }
    }
  }
  // Turnos vivos del Sitio B y TODOS los del guarda de prueba en la empresa de prueba (cualquier sitio): uno que quedó
  // en el Sitio A (Maestro, rondas o la copia de datos del staging) choca con el turno nuevo (shifts_no_overlap).
  // Se puede hacer porque la fila (ci/fila-e2e.sh) garantiza que ninguna otra prueba usa a este guarda ahora.
  const g = (await rest('admin', `profiles?username=eq.e2eguarda&select=id`))[0].id;
  const sh = await rest('admin', `shifts?company_id=eq.${COMPANY}&cancelled=eq.false&ends_at=gt.${new Date(Date.now() - 864e5).toISOString()}&or=(site_id.eq.${SITE},guard_id.eq.${g})&select=id`);
  for (const s of sh) await rest('admin', `shifts?id=eq.${s.id}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } });
  return { panicosCerrados: panicos, alertasCerradas: open.length, turnosCancelados: sh.length };
}

// Entra quien tiene turno: le carga al guarda de prueba un turno en ese puesto desde ahora, como lo haría el administrador, y cancela
// el que ya tenía (nadie tiene dos a la vez).
async function leToca(sitio, puesto) {
  const g = (await rest('admin', `profiles?username=eq.e2eguarda&select=id`))[0].id;
  const now = Date.now();
  const vivos = await rest('admin', `shifts?guard_id=eq.${g}&cancelled=eq.false&ends_at=gt.${new Date(now - 60e3).toISOString()}&select=id`);
  for (const x of vivos) await rest('admin', `shifts?id=eq.${x.id}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } });
  await rest('admin', 'shifts', { method: 'POST', body: { company_id: COMPANY, site_id: sitio, post_id: puesto, guard_id: g,
    starts_at: new Date(now - 30e3).toISOString(), ends_at: new Date(now + 7 * 3600e3).toISOString(), notes: 'E2E simulacro' } });
}

async function createShift(minutosAtras = 40) {
  const g = (await rest('admin', `profiles?username=eq.e2eguarda&select=id`))[0].id;
  const now = Date.now();
  const row = { company_id: COMPANY, site_id: SITE, guard_id: g, starts_at: new Date(now - minutosAtras * 60e3).toISOString(), ends_at: new Date(now + 7 * 3600e3).toISOString(), notes: 'E2E simulacro' };
  const r = await rest('admin', 'shifts', { method: 'POST', body: row });
  return { shiftId: r[0].id, guardId: g };
}

if (require.main === module) {
  (async () => {
    console.log(await reset());
  })().catch((e) => { console.error(e.message); process.exit(1); });
}
module.exports = { reset, createShift, leToca, cerrarPanicos };
