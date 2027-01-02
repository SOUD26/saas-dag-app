// modo: simular
// Mandar a cubrir un puesto solo a un guarda que hoy ya inició turno y ya salió de su puesto (lo entregó, o el
// administrador le cerró el turno). El servidor contestaba "Este turno ya no se puede cubrir (estado: terminado)", porque el
// turno de cobertura recién creado tomaba la llegada y la salida del anterior (C36 de docs/disenos/entra-quien-tiene-turno.md).
module.exports = async (aud) => {
  const { dormir, persona, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, esperar, resultados, leToca, entrar } = require('../pendientes')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [yoSup.id]);
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  // Entra a Portón en el último minuto y medio de un turno de una hora. Devuelve cómo esperar a que esa hora pase: mientras su turno
  // no termine, mandarlo a otro puesto es cambiarlo de puesto, no mandarlo a cubrir.
  const alFinal = async (g) => {
    await leToca(admin, S, g, porton, 1 / 40, 60); const fin = Date.now() + 90e3; await entrar(admin, S, g, porton); await dormir(30e3);
    return () => dormir(Math.max(5000, fin - Date.now() + 5000));
  };
  const cerrarTurno = async (g, motivo) => {
    const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id });
    if (!v) throw new Error(`no hay turno abierto de ${g.nombre}`);
    await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: motivo });
  };
  const roja = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.post_id === garita && /Puesto sin guarda/.test(a.title) && !a.resolved_at);
  const manda = (g) => admin.rpc('site_cover_open', { p_site: S.id, p_covered_by: g.id, p_until: hasta(120), p_note: 'Prueba de Claude: vaya a cubrir Garita', p_eta: hasta(15), p_post: garita, p_replace: false })
    .then(() => 'aceptado', (e) => `rechazado: ${String(e.message).slice(0, 220)}`);
  try {
    await aud.entrar('company_admin');
    // Garita queda sola: Guarda Tres la recibe y el administrador le cierra el turno (roja al instante).
    await entrar(admin, S, gc, garita); await dormir(5000);
    await cerrarTurno(gc, 'Prueba de Claude: se fue sin entregar');
    await esperar('roja en Garita', roja, { max: 420, cada: 5 });
    await paso('Cubrir-0 (control) Mandar a Garita a un guarda que hoy no ha trabajado: se acepta', [], async () => {
      const r = await manda(gb); if (r !== 'aceptado') throw new Error(r);
      const [p] = await gb.rpc('my_cover_pending', {}); await gb.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'otro', p_note: 'Prueba de Claude: se libera' });
      return r;
    });
    await paso('Cubrir-1 Mandar a Garita a un guarda que inició turno hace un minuto en Portón y ya lo entregó: se acepta', [], async () => {
      const termina = await alFinal(ga); await ga.puesto(porton, 'delivery'); await termina();
      const r = await manda(ga); if (r !== 'aceptado') throw new Error(r);
      const [p] = await ga.rpc('my_cover_pending', {}); await ga.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'otro', p_note: 'Prueba de Claude: se libera' });
      return r;
    });
    await paso('Cubrir-2 Mandar a Garita a un guarda al que el administrador le cerró el turno de Portón hace un momento: se acepta', [], async () => {
      const termina = await alFinal(gb); await cerrarTurno(gb, 'Prueba de Claude: lo mueven a otro puesto'); await termina();
      const r = await manda(gb); if (r !== 'aceptado') throw new Error(r);
      return r;
    });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
